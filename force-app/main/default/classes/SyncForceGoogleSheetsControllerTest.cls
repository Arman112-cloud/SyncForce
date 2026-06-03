@isTest
public class SyncForceGoogleSheetsControllerTest {

    @testSetup
    static void setup() {
        Connection__c conn = new Connection__c(
            Name = 'Google Drive - Test',
            Type__c = 'Google Drive',
            Status__c = 'Active',
            Token__c = 'mock_token_123',
            Refresh_Token__c = 'mock_refresh_123',
            Account_Email__c = 'test@example.com'
        );
        insert conn;

        Google_Sheets_Sync__c sync = new Google_Sheets_Sync__c(
            Name = 'Account Sync',
            Salesforce_Object__c = 'Account',
            Spreadsheet_Name__c = 'Account Master',
            Spreadsheet_Id__c = 'mock_sheet_123',
            Worksheet_Name__c = 'Accounts',
            Sync_Direction__c = 'Salesforce -> Sheet',
            Sync_Frequency__c = 'Real-time (Triggers + Webhooks)',
            Field_Mapping__c = '[{"sfField":"Name","sheetColumn":"Account Name"}]',
            Status__c = 'Active',
            Records_Synced__c = 0
        );
        insert sync;
    }

    @isTest
    static void testController() {
        Test.startTest();
        Connection__c conn = SyncForceGoogleSheetsController.getGoogleConnection();
        System.assertNotEquals(null, conn);

        try {
            String authUrl = SyncForceGoogleSheetsController.getGoogleAuthUrl(conn.Id);
            System.assert(authUrl != null);
        } catch (Exception e) {}

        List<Map<String, String>> objects = SyncForceGoogleSheetsController.getSalesforceObjects();
        System.assert(!objects.isEmpty());

        List<Map<String, Object>> fields = SyncForceGoogleSheetsController.getObjectFields('Account');
        System.assert(!fields.isEmpty());

        List<Map<String, String>> sysUsers = SyncForceGoogleSheetsController.getSystemUsers();
        System.assert(!sysUsers.isEmpty());

        List<Google_Sheets_Sync__c> configs = SyncForceGoogleSheetsController.getSyncConfigs();
        System.assertEquals(1, configs.size());

        Google_Sheets_Sync__c saved = SyncForceGoogleSheetsController.saveSyncConfig(
            configs[0].Id, 'Updated Name', 'Account', 'Account Master', 'mock_sheet_123', 'Accounts',
            'Desc', 'Salesforce -> Sheet', 'Real-time (Triggers + Webhooks)', 
            '[{"sfField":"Name","sheetColumn":"Account Name"}]', 'Salesforce Wins', 
            'Delete records in both systems', 3, '5 Minutes', 'Active'
        );
        System.assertEquals('Updated Name', saved.Name);

        SyncForceGoogleSheetsController.toggleSyncStatus(saved.Id);
        Google_Sheets_Sync__c toggled = [SELECT Status__c FROM Google_Sheets_Sync__c WHERE Id = :saved.Id];
        System.assertEquals('Inactive', toggled.Status__c);

        List<Map<String, String>> sheets = SyncForceGoogleSheetsController.getGoogleSpreadsheets();
        System.assert(!sheets.isEmpty());

        List<Map<String, String>> worksheets = SyncForceGoogleSheetsController.getGoogleWorksheets('mock_sheet_123');
        System.assert(!worksheets.isEmpty());

        Map<String, Object> stats = SyncForceGoogleSheetsController.getSyncStats();
        System.assert(stats.containsKey('activeSyncs'));

        List<Execution_Log__c> logs = SyncForceGoogleSheetsController.getSyncLogs(saved.Id);
        System.assertEquals(0, logs.size());

        SyncForceGoogleSheetsController.triggerManualSync(saved.Id);
        
        SyncForceGoogleSheetsController.disconnectGoogle();
        Connection__c disconnected = SyncForceGoogleSheetsController.getGoogleConnection();
        System.assertEquals(null, disconnected);

        SyncForceGoogleSheetsController.deleteSyncConfig(saved.Id);
        System.assertEquals(0, [SELECT COUNT() FROM Google_Sheets_Sync__c]);
        Test.stopTest();
    }

    @isTest
    static void testTriggerHandlerAndEngine() {
        SyncForceSheetsTriggerDeployer.mockTriggerDeployed = false;
        Google_Sheets_Sync__c sync = [SELECT Id, Field_Mapping__c FROM Google_Sheets_Sync__c LIMIT 1];
        sync.Field_Mapping__c = '[{"sfField":"Id","sheetColumn":"Account ID"},{"sfField":"Name","sheetColumn":"Account Name"}]';
        update sync;
        
        Account acc = new Account(Name = 'Test Account');
        
        Test.startTest();
        // Test Insert
        insert acc;
        
        // Test Update
        acc.Name = 'Updated Test Account';
        update acc;
        
        // Test Delete
        delete acc;
        
        // Test Trigger deployer checks
        Boolean isDeployed = SyncForceSheetsTriggerDeployer.isTriggerDeployed('Account');
        System.assertEquals(false, isDeployed);
        
        SyncForceSheetsTriggerDeployer.getSessionId();
        
        Test.stopTest();
    }

    @isTest
    static void testTwoWayAndCasting() {
        Google_Sheets_Sync__c sync = [SELECT Id, Sync_Direction__c FROM Google_Sheets_Sync__c LIMIT 1];
        
        Test.startTest();
        // Test Two-way Sync manual trigger
        sync.Sync_Direction__c = 'Two-way Sync';
        update sync;
        SyncForceGoogleSheetsController.triggerManualSync(sync.Id);
        
        // Test Sheet -> Salesforce manual trigger
        sync.Sync_Direction__c = 'Sheet -> Salesforce';
        update sync;
        SyncForceGoogleSheetsController.triggerManualSync(sync.Id);
        
        // Test casting helpers
        DescribeFieldResult nameFieldDesc = Account.Name.getDescribe();
        DescribeFieldResult annualRevenueDesc = Account.AnnualRevenue.getDescribe();
        DescribeFieldResult numberOfEmployeesDesc = Account.NumberOfEmployees.getDescribe();
        
        System.assertEquals('Test Name', SyncForceGoogleSheetsEngine.castValue('Test Name', nameFieldDesc));
        System.assertEquals(12345.67, SyncForceGoogleSheetsEngine.castValue('12345.67', annualRevenueDesc));
        System.assertEquals(100, SyncForceGoogleSheetsEngine.castValue('100', numberOfEmployeesDesc));
        System.assertEquals(null, SyncForceGoogleSheetsEngine.castValue(null, nameFieldDesc));
        System.assertEquals(null, SyncForceGoogleSheetsEngine.castValue('   ', nameFieldDesc));
        Test.stopTest();
    }

    @isTest
    static void testAppsScriptRestAndConfig() {
        Google_Sheets_Sync__c sync = [SELECT Id FROM Google_Sheets_Sync__c LIMIT 1];
        
        Test.startTest();
        // Test controller config retrieval
        Map<String, String> config = SyncForceGoogleSheetsController.getAppsScriptConfig(sync.Id);
        System.assertNotEquals(null, config);
        System.assert(config.containsKey('instanceUrl'));
        System.assert(config.containsKey('sessionId'));
        
        // Test Rest Endpoint POST call
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/GoogleSheetsSync';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{"syncId":"' + sync.Id + '"}');
        
        RestContext.request = req;
        RestContext.response = res;
        
        SyncForceGoogleSheetsRestService.syncSheet();
        System.assertEquals(200, res.statusCode);
        System.assertEquals('Success', res.responseBody.toString());
        
        // Test Rest Endpoint missing param failure
        req.requestBody = Blob.valueOf('{}');
        SyncForceGoogleSheetsRestService.syncSheet();
        System.assertEquals(400, res.statusCode);
        
        // Test exception scenario
        req.requestBody = Blob.valueOf('{invalid-json}');
        SyncForceGoogleSheetsRestService.syncSheet();
        System.assertEquals(500, res.statusCode);
        
        Test.stopTest();
    }
}