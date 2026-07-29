public with sharing class SyncForceGoogleSheetsController {

    @AuraEnabled(cacheable=false)
    public static Connection__c getGoogleConnection() {
        List<Connection__c> conns = [SELECT Id, Name, Type__c, Status__c, Account_Name__c, Account_Email__c, Token__c, Refresh_Token__c, CreatedDate 
                                     FROM Connection__c 
                                     WHERE Type__c = 'Google Drive' AND Status__c = 'Active' 
                                     ORDER BY CreatedDate DESC LIMIT 1];
        return conns.isEmpty() ? null : conns[0];
    }

    @AuraEnabled
    public static String getGoogleAuthUrl(String connectionId) {
        SyncForce_App_Setting__mdt driveSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        if (driveSetting == null) {
            throw new AuraHandledException('Google Drive/Sheets authentication configuration is missing in Custom Metadata.');
        }
        
        String clientId = driveSetting.Client_ID__c;
        String scope = driveSetting.Scopes__c;
        String authUrl = driveSetting.Auth_URL__c;
        String redirectPath = driveSetting.Redirect_URI_Path__c != null ? driveSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;
        
        String state = 'GoogleDrive';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }
        
        return authUrl +
               '?client_id=' + clientId +
               '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8') +
               '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
               '&access_type=offline' +
               '&prompt=select_account%20consent' +
               '&response_type=code' +
               '&state=' + state;
    }

    @AuraEnabled
    public static void disconnectGoogle() {
        List<Connection__c> conns = [SELECT Id, Status__c FROM Connection__c WHERE Type__c = 'Google Drive' AND Status__c = 'Active'];
        for (Connection__c c : conns) {
            c.Status__c = 'Inactive';
        }
        if (!conns.isEmpty()) {
            update conns;
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getSalesforceObjects() {
        List<Map<String, String>> results = new List<Map<String, String>>();
        Set<String> allowedStandardObjects = new Set<String>{'Account', 'Contact', 'Lead', 'Opportunity', 'Case', 'Campaign', 'Product2', 'Pricebook2', 'Order', 'Contract', 'Asset', 'Task', 'Event'};
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
        for (Schema.SObjectType sobjType : gd.values()) {
            Schema.DescribeSObjectResult describe = sobjType.getDescribe();
            String name = describe.getName();
            if ((describe.isCustom() || allowedStandardObjects.contains(name)) &&
                describe.isQueryable() && describe.isCreateable() && describe.isUpdateable() && 
                !describe.isCustomSetting() && !name.endsWith('Share') && !name.endsWith('History') && 
                !name.endsWith('Feed') && !name.endsWith('ChangeEvent') && !name.endsWith('__mdt') && 
                !name.endsWith('__x')) {
                results.add(new Map<String, String>{
                    'label' => describe.getLabel(),
                    'value' => name
                });
            }
        }
        return results;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getObjectFields(String objectName) {
        List<Map<String, Object>> options = new List<Map<String, Object>>();
        try {
            Map<String, SObjectField> fieldMap = Schema.getGlobalDescribe().get(objectName).getDescribe().fields.getMap();
            for (String fieldName : fieldMap.keySet()) {
                DescribeFieldResult fr = fieldMap.get(fieldName).getDescribe();
                if (fr.isAccessible()) {
                    Map<String, Object> fieldInfo = new Map<String, Object>{
                        'label' => fr.getLabel(),
                        'value' => fr.getName(),
                        'type' => String.valueOf(fr.getType()).toLowerCase()
                    };
                    options.add(fieldInfo);
                }
            }
        } catch (Exception e) {
            System.debug('Error fetching fields: ' + e.getMessage());
        }
        return options;
    }

    @AuraEnabled(cacheable=false)
    public static List<Google_Sheets_Sync__c> getSyncConfigs() {
        return [SELECT Id, Name, Salesforce_Object__c, Spreadsheet_Name__c, Spreadsheet_Id__c, Worksheet_Name__c, 
                       Description__c, Sync_Direction__c, Sync_Frequency__c, Field_Mapping__c, Conflict_Resolution__c, 
                       Delete_Behavior__c, Retry_Attempts__c, Retry_Interval__c, Status__c, Last_Sync__c, Records_Synced__c, Connection__c
                FROM Google_Sheets_Sync__c ORDER BY CreatedDate DESC];
    }

    @AuraEnabled
    public static Google_Sheets_Sync__c saveSyncConfig(String syncId, String name, String obj, String spreadsheetName, 
                                                      String spreadsheetId, String worksheetName, String description, 
                                                      String direction, String frequency, String fieldMappingJson, 
                                                      String conflictResolution, String deleteBehavior, Integer retryAttempts, 
                                                      String retryInterval, String status) {
        try {
            Connection__c conn = getGoogleConnection();
            
            // Handle real Google Sheets creation if selected
            String finalSpreadsheetId = spreadsheetId;
            if (conn != null && !conn.Token__c.startsWith('mock_')) {
                if (String.isBlank(spreadsheetId) || spreadsheetId == 'create_new' || spreadsheetId.startsWith('mock_create')) {
                    finalSpreadsheetId = createRealSpreadsheet(spreadsheetName, worksheetName, conn.Token__c, conn.Id);
                } else {
                    ensureRealWorksheetExists(spreadsheetId, worksheetName, conn.Token__c, conn.Id);
                }
                // Write/update the header columns immediately to the Google Sheet
                SyncForceGoogleSheetsEngine.writeHeadersToSheet(finalSpreadsheetId, worksheetName, fieldMappingJson, conn.Token__c, conn.Id);
            } else if (String.isBlank(spreadsheetId) || spreadsheetId == 'create_new' || spreadsheetId.startsWith('mock_create')) {
                finalSpreadsheetId = 'mock_sheet_' + Integer.valueOf(Math.random() * 100000);
            }

            Google_Sheets_Sync__c sync;
            if (String.isNotBlank(syncId)) {
                sync = [SELECT Id FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
            } else {
                sync = new Google_Sheets_Sync__c();
                sync.Records_Synced__c = 0;
            }

            sync.Name = name;
            sync.Salesforce_Object__c = obj;
            sync.Spreadsheet_Name__c = spreadsheetName;
            sync.Spreadsheet_Id__c = finalSpreadsheetId;
            sync.Worksheet_Name__c = worksheetName;
            sync.Description__c = description;
            sync.Sync_Direction__c = direction;
            sync.Sync_Frequency__c = frequency;
            sync.Field_Mapping__c = fieldMappingJson;
            sync.Conflict_Resolution__c = conflictResolution;
            sync.Delete_Behavior__c = deleteBehavior;
            sync.Retry_Attempts__c = retryAttempts != null ? retryAttempts : 3;
            sync.Retry_Interval__c = retryInterval;
            sync.Status__c = status;
            if (conn != null) {
                sync.Connection__c = conn.Id;
            }

            upsert sync;

            // Deploy trigger if active
            if (status == 'Active' && String.isNotBlank(obj)) {
                if (!SyncForceSheetsTriggerDeployer.isTriggerDeployed(obj)) {
                    SyncForceSheetsTriggerDeployer.deployTriggerAsync(obj);
                }
            }

            return sync;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to save configuration: ' + e.getMessage());
        }
    }

    private static String createRealSpreadsheet(String title, String sheetTitle, String token, Id connectionId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        
        Map<String, Object> body = new Map<String, Object>{
            'properties' => new Map<String, Object>{
                'title' => title
            },
            'sheets' => new List<Map<String, Object>>{
                new Map<String, Object>{
                    'properties' => new Map<String, Object>{
                        'title' => sheetTitle
                    }
                }
            }
        };
        req.setBody(JSON.serialize(body));
        
        Http http = new Http();
        HttpResponse res = http.send(req);
        if (res.getStatusCode() == 401) {
            String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
            req.setHeader('Authorization', 'Bearer ' + newToken);
            res = http.send(req);
        }
        
        if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
            Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            return (String) resp.get('spreadsheetId');
        } else {
            throw new CalloutException('Failed to create Google Spreadsheet: ' + res.getBody());
        }
    }

    private static void ensureRealWorksheetExists(String spreadsheetId, String sheetTitle, String token, Id connectionId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId);
        req.setMethod('GET');
        req.setHeader('Authorization', 'Bearer ' + token);
        
        Http http = new Http();
        HttpResponse res = http.send(req);
        if (res.getStatusCode() == 401) {
            String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
            req.setHeader('Authorization', 'Bearer ' + newToken);
            res = http.send(req);
        }
        
        Boolean exists = false;
        if (res.getStatusCode() == 200) {
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            List<Object> sheets = (List<Object>) body.get('sheets');
            if (sheets != null) {
                for (Object sheetObj : sheets) {
                    Map<String, Object> s = (Map<String, Object>) sheetObj;
                    Map<String, Object> props = (Map<String, Object>) s.get('properties');
                    if (props != null && String.valueOf(props.get('title')) == sheetTitle) {
                        exists = true;
                        break;
                    }
                }
            }
        }
        
        if (!exists) {
            HttpRequest addReq = new HttpRequest();
            addReq.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId + ':batchUpdate');
            addReq.setMethod('POST');
            addReq.setHeader('Authorization', 'Bearer ' + token);
            addReq.setHeader('Content-Type', 'application/json');
            
            Map<String, Object> addBody = new Map<String, Object>{
                'requests' => new List<Map<String, Object>>{
                    new Map<String, Object>{
                        'addSheet' => new Map<String, Object>{
                            'properties' => new Map<String, Object>{
                                'title' => sheetTitle
                            }
                        }
                    }
                }
            };
            addReq.setBody(JSON.serialize(addBody));
            HttpResponse addRes = http.send(addReq);
            if (addRes.getStatusCode() == 401) {
                String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
                addReq.setHeader('Authorization', 'Bearer ' + newToken);
                addRes = http.send(addReq);
            }
            
            if (addRes.getStatusCode() != 200) {
                throw new CalloutException('Failed to add sheet/worksheet to spreadsheet: ' + addRes.getBody());
            }
        }
    }

    @AuraEnabled
    public static void deleteSyncConfig(Id syncId) {
        delete [SELECT Id FROM Google_Sheets_Sync__c WHERE Id = :syncId];
    }

    @AuraEnabled
    public static void toggleSyncStatus(Id syncId) {
        Google_Sheets_Sync__c sync = [SELECT Id, Status__c, Salesforce_Object__c FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
        sync.Status__c = (sync.Status__c == 'Active' ? 'Inactive' : 'Active');
        update sync;

        if (sync.Status__c == 'Active' && String.isNotBlank(sync.Salesforce_Object__c)) {
            if (!SyncForceSheetsTriggerDeployer.isTriggerDeployed(sync.Salesforce_Object__c)) {
                SyncForceSheetsTriggerDeployer.deployTriggerAsync(sync.Salesforce_Object__c);
            }
        }
    }

    @AuraEnabled
    public static List<Map<String, String>> getGoogleSpreadsheets() {
        List<Map<String, String>> options = new List<Map<String, String>>();
        try {
            Connection__c conn = getGoogleConnection();
            if (conn == null) {
                return getMockSpreadsheets();
            }

            String token = conn.Token__c;
            if (token != null && token.startsWith('mock_')) {
                return getMockSpreadsheets();
            }

            HttpRequest req = new HttpRequest();
            String query = 'mimeType=\'application/vnd.google-apps.spreadsheet\' and trashed=false';
            req.setEndpoint('https://www.googleapis.com/drive/v3/files?q=' + EncodingUtil.urlEncode(query, 'UTF-8') + '&fields=files(id,name)&pageSize=100');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + token);

            Http http = new Http();
            HttpResponse res = http.send(req);

            if (res.getStatusCode() == 401 && String.isNotBlank(conn.Refresh_Token__c)) {
                token = SyncForceEngine.refreshGoogleDriveToken(conn.Id);
                req.setHeader('Authorization', 'Bearer ' + token);
                res = http.send(req);
            }

            if (res.getStatusCode() == 200) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> files = (List<Object>) body.get('files');
                if (files != null) {
                    for (Object fileObj : files) {
                        Map<String, Object> f = (Map<String, Object>) fileObj;
                        options.add(new Map<String, String>{
                            'label' => (String) f.get('name'),
                            'value' => (String) f.get('id')
                        });
                    }
                }
            } else {
                return getMockSpreadsheets();
            }
        } catch (Exception e) {
            return getMockSpreadsheets();
        }
        return options;
    }

    private static List<Map<String, String>> getMockSpreadsheets() {
        return new List<Map<String, String>>{
            new Map<String, String>{ 'label' => 'Account Master', 'value' => 'mock_spreadsheet_acc' },
            new Map<String, String>{ 'label' => 'Contact Sync', 'value' => 'mock_spreadsheet_con' },
            new Map<String, String>{ 'label' => 'Opportunity Tracker', 'value' => 'mock_spreadsheet_opp' },
            new Map<String, String>{ 'label' => 'Lead Management', 'value' => 'mock_spreadsheet_lead' }
        };
    }

    @AuraEnabled
    public static List<Map<String, String>> getGoogleWorksheets(String spreadsheetId) {
        List<Map<String, String>> options = new List<Map<String, String>>();
        try {
            Connection__c conn = getGoogleConnection();
            if (conn == null || spreadsheetId.startsWith('mock_')) {
                return getMockWorksheets();
            }

            String token = conn.Token__c;
            if (token != null && token.startsWith('mock_')) {
                return getMockWorksheets();
            }

            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId);
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + token);

            Http http = new Http();
            HttpResponse res = http.send(req);

            if (res.getStatusCode() == 401 && String.isNotBlank(conn.Refresh_Token__c)) {
                token = SyncForceEngine.refreshGoogleDriveToken(conn.Id);
                req.setHeader('Authorization', 'Bearer ' + token);
                res = http.send(req);
            }

            if (res.getStatusCode() == 200) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> sheets = (List<Object>) body.get('sheets');
                if (sheets != null) {
                    for (Object sheetObj : sheets) {
                        Map<String, Object> s = (Map<String, Object>) sheetObj;
                        Map<String, Object> props = (Map<String, Object>) s.get('properties');
                        if (props != null) {
                            options.add(new Map<String, String>{
                                'label' => (String) props.get('title'),
                                'value' => (String) props.get('title')
                            });
                        }
                    }
                }
            } else {
                return getMockWorksheets();
            }
        } catch (Exception e) {
            return getMockWorksheets();
        }
        return options;
    }

    private static List<Map<String, String>> getMockWorksheets() {
        return new List<Map<String, String>>{
            new Map<String, String>{ 'label' => 'Accounts', 'value' => 'Accounts' },
            new Map<String, String>{ 'label' => 'Contacts', 'value' => 'Contacts' },
            new Map<String, String>{ 'label' => 'Opportunities', 'value' => 'Opportunities' },
            new Map<String, String>{ 'label' => 'Leads', 'value' => 'Leads' }
        };
    }

    @AuraEnabled
    public static Map<String, Object> getSyncStats() {
        Connection__c conn = getGoogleConnection();
        Integer activeCount = [SELECT COUNT() FROM Google_Sheets_Sync__c WHERE Status__c = 'Active'];
        
        AggregateResult[] groupedResults = [SELECT SUM(Records_Synced__c) totalSynced FROM Google_Sheets_Sync__c];
        Decimal recordsSynced = 0;
        if (!groupedResults.isEmpty() && groupedResults[0].get('totalSynced') != null) {
            recordsSynced = (Decimal) groupedResults[0].get('totalSynced');
        }

        Integer failedCount = [SELECT COUNT() FROM Execution_Log__c WHERE Status__c = 'Failed' AND Google_Sheets_Sync__c != null];
        
        List<Google_Sheets_Sync__c> lastSyncs = [SELECT Last_Sync__c FROM Google_Sheets_Sync__c WHERE Last_Sync__c != null ORDER BY Last_Sync__c DESC LIMIT 1];
        DateTime lastSyncTime = !lastSyncs.isEmpty() ? lastSyncs[0].Last_Sync__c : null;

        return new Map<String, Object>{
            'connectedEmail' => conn != null ? conn.Account_Email__c : 'Not Connected',
            'connectionStatus' => conn != null ? conn.Status__c : 'Disconnected',
            'activeSyncs' => activeCount,
            'recordsSynced' => recordsSynced,
            'failedSyncs' => failedCount,
            'lastSyncTime' => lastSyncTime != null ? lastSyncTime.format('yyyy-MM-dd HH:mm:ss') : 'Never'
        };
    }

    @AuraEnabled
    public static void triggerManualSync(Id syncId) {
        try {
            Google_Sheets_Sync__c sync = [SELECT Id, Sync_Direction__c FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
            if (sync.Sync_Direction__c == 'Sheet -> Salesforce') {
                SyncForceGoogleSheetsEngine.syncSheetToSalesforce(syncId);
            } else if (sync.Sync_Direction__c == 'Two-way Sync') {
                SyncForceGoogleSheetsEngine.syncSheetToSalesforce(syncId);
                SyncForceGoogleSheetsEngine.syncAllRecordsAsync(syncId);
            } else {
                SyncForceGoogleSheetsEngine.syncAllRecords(syncId);
            }
        } catch (Exception e) {
            throw new AuraHandledException('Manual Sync failed: ' + e.getMessage());
        }
    }

    @AuraEnabled(cacheable=false)
    public static List<Execution_Log__c> getSyncLogs(Id syncId) {
        if (syncId == null) {
            return [SELECT Id, Name, Status__c, Execution_Time__c, Target_Record_Id__c, Error_Message__c, CreatedDate 
                    FROM Execution_Log__c WHERE Google_Sheets_Sync__c != null ORDER BY CreatedDate DESC LIMIT 50];
        }
        return [SELECT Id, Name, Status__c, Execution_Time__c, Target_Record_Id__c, Error_Message__c, CreatedDate 
                FROM Execution_Log__c WHERE Google_Sheets_Sync__c = :syncId ORDER BY CreatedDate DESC LIMIT 50];
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, String> getCurrentUser() {
        User u = [SELECT Name, Email, Profile.Name, SmallPhotoUrl FROM User WHERE Id = :UserInfo.getUserId() LIMIT 1];
        return new Map<String, String>{
            'name' => u.Name,
            'email' => u.Email,
            'role' => u.Profile.Name,
            'avatar' => u.SmallPhotoUrl
        };
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getSystemUsers() {
        List<Map<String, String>> results = new List<Map<String, String>>();
        for (User u : [SELECT Name, Email, Profile.Name, SmallPhotoUrl FROM User WHERE IsActive = true ORDER BY Name LIMIT 10]) {
            results.add(new Map<String, String>{
                'name' => u.Name,
                'email' => u.Email,
                'role' => u.Profile.Name,
                'avatar' => u.SmallPhotoUrl != null ? u.SmallPhotoUrl : '/profilephoto/005/T'
            });
        }
        return results;
    }

    @AuraEnabled
    public static Map<String, String> getAppsScriptConfig(Id syncId) {
        String instanceUrl = Url.getOrgDomainUrl().toExternalForm();
        String sessionId = SyncForceSheetsTriggerDeployer.getSessionId();
        return new Map<String, String>{
            'instanceUrl' => instanceUrl,
            'sessionId' => sessionId
        };
    }
}