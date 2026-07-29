@isTest
public class ShopifyIntegrationServiceTest {

    public class ShopifyMockCallout implements HttpCalloutMock {
        public HTTPResponse respond(HTTPRequest req) {
            String endpoint = req.getEndpoint();
            String method = req.getMethod();
            
            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            
            if (endpoint.contains('/customers/search.json')) {
                res.setStatusCode(200);
                res.setBody('{"customers":[{"id":12345678,"email":"test@example.com","first_name":"Test","last_name":"User"}]}');
            } else if (endpoint.contains('/customers/') && method == 'DELETE') {
                res.setStatusCode(200);
                res.setBody('{}');
            } else if (endpoint.contains('/customers.json') || (endpoint.contains('/customers/') && method == 'PUT')) {
                res.setStatusCode(200);
                res.setBody('{"customer":{"id":12345678,"email":"test@example.com","first_name":"Test","last_name":"User"}}');
            } else {
                res.setStatusCode(200);
                res.setBody('{}');
            }
            return res;
        }
    }

    @testSetup
    static void setup() {
        Connection__c conn = new Connection__c(
            Name = 'Shopify - Test Store',
            Type__c = 'Shopify',
            Status__c = 'Active',
            Token__c = 'mock_token_123',
            Instance_URL__c = 'test-store.myshopify.com'
        );
        insert conn;
    }

    @isTest
    static void testSaveSyncConfigAndTriggers() {
        Test.setMock(HttpCalloutMock.class, new ShopifyMockCallout());

        String configJson = '[{' +
            '"sfObject": "Contact",' +
            '"shopifyObject": "Customer",' +
            '"fieldMappings": [' +
                '{"sfField": "FirstName", "shopifyField": "first_name"},' +
                '{"sfField": "LastName", "shopifyField": "last_name"},' +
                '{"sfField": "Email", "shopifyField": "email"}' +
            ']' +
        '}]';

        Test.startTest();
        String result = SyncForceController.saveShopifySyncConfig(configJson);
        System.assertEquals('Success', result);

        // Verify workflows created
        List<Workflow__c> wfs = [SELECT Id, Trigger_Type__c FROM Workflow__c WHERE Trigger_App__c = 'Shopify'];
        System.assertEquals(3, wfs.size(), 'Should have created Creation, Update, and Deletion workflows.');

        // Test SF -> Shopify trigger flow (insert contact)
        Contact c = new Contact(
            FirstName = 'John',
            LastName = 'Doe',
            Email = 'john.doe@example.com'
        );
        insert c;
        Test.stopTest();
    }

    @isTest
    static void testUpsertAndUpdateWorkflow() {
        Test.setMock(HttpCalloutMock.class, new ShopifyMockCallout());

        Connection__c conn = [SELECT Id FROM Connection__c LIMIT 1];
        Workflow__c wf = new Workflow__c(
            Name = 'Contact ↔ Customer',
            Trigger_App__c = 'Shopify',
            Action_App__c = 'Salesforce',
            Status__c = 'Active',
            Config_JSON__c = '[{"sfField":"FirstName","shopifyField":"first_name"},{"sfField":"LastName","shopifyField":"last_name"},{"sfField":"Email","shopifyField":"email"}]',
            Object_Name__c = 'Contact',
            Connection__c = conn.Id,
            Trigger_Type__c = 'Record Update'
        );
        insert wf;

        Contact c = new Contact(
            FirstName = 'Original',
            LastName = 'User',
            Email = 'original@example.com'
        );
        
        SyncForceTriggerHandler.isTriggerDisabled = true;
        insert c;
        SyncForceTriggerHandler.isTriggerDisabled = false;

        Test.startTest();
        c.FirstName = 'Updated';
        update c;
        Test.stopTest();
    }

    @isTest
    static void testDeleteWorkflow() {
        Test.setMock(HttpCalloutMock.class, new ShopifyMockCallout());

        Connection__c conn = [SELECT Id FROM Connection__c LIMIT 1];
        
        Workflow__c wf = new Workflow__c(
            Name = 'Contact ↔ Customer',
            Trigger_App__c = 'Shopify',
            Action_App__c = 'Salesforce',
            Status__c = 'Active',
            Config_JSON__c = '[{"sfField":"FirstName","shopifyField":"first_name"},{"sfField":"LastName","shopifyField":"last_name"},{"sfField":"Email","shopifyField":"email"}]',
            Object_Name__c = 'Contact',
            Connection__c = conn.Id,
            Trigger_Type__c = 'Record Deletion'
        );
        insert wf;

        Contact c = new Contact(
            FirstName = 'Delete',
            LastName = 'Me',
            Email = 'delete.me@example.com'
        );
        
        SyncForceTriggerHandler.isTriggerDisabled = true;
        insert c;
        
        // Save initial mapping so that delete workflow has something to find
        Shopify_Mapping__c mapRec = new Shopify_Mapping__c(
            Salesforce_Record_Id__c = String.valueOf(c.Id),
            Shopify_Record_Id__c = '12345678',
            Shopify_Object_Type__c = 'Customer',
            Connection__c = conn.Id
        );
        insert mapRec;
        SyncForceTriggerHandler.isTriggerDisabled = false;

        Test.startTest();
        delete c;
        Test.stopTest();

        List<Shopify_Mapping__c> finalMaps = [SELECT Id FROM Shopify_Mapping__c WHERE Id = :mapRec.Id];
        System.assertEquals(0, finalMaps.size(), 'Mapping should be deleted.');
    }

    @isTest
    static void testWebhookCreateUpdate() {
        Connection__c conn = [SELECT Id FROM Connection__c LIMIT 1];
        
        Workflow__c wf = new Workflow__c(
            Name = 'Contact ↔ Customer',
            Trigger_App__c = 'Shopify',
            Action_App__c = 'Salesforce',
            Status__c = 'Active',
            Config_JSON__c = '[{"sfField":"FirstName","shopifyField":"first_name"},{"sfField":"LastName","shopifyField":"last_name"},{"sfField":"Email","shopifyField":"email"}]',
            Object_Name__c = 'Contact',
            Connection__c = conn.Id,
            Trigger_Type__c = 'Record Creation'
        );
        insert wf;

        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/ShopifyWebhook';
        req.httpMethod = 'POST';
        req.headers.put('X-Shopify-Topic', 'customers/create');
        req.requestBody = Blob.valueOf('{' +
            '"id": 12345678,' +
            '"email": "webhook.user@example.com",' +
            '"first_name": "Webhook",' +
            '"last_name": "User"' +
        '}');

        RestContext.request = req;
        RestContext.response = res;

        Test.startTest();
        ShopifyWebhookListener.handleWebhook();
        Test.stopTest();

        System.assertEquals(200, res.statusCode);
        
        // Verify Contact was created in Salesforce
        List<Contact> contacts = [SELECT FirstName, LastName, Email FROM Contact WHERE Email = 'webhook.user@example.com'];
        System.assertEquals(1, contacts.size());
        System.assertEquals('Webhook', contacts[0].FirstName);
        System.assertEquals('User', contacts[0].LastName);

        // Verify mapping was saved
        List<Shopify_Mapping__c> maps = [SELECT Salesforce_Record_Id__c, Shopify_Record_Id__c FROM Shopify_Mapping__c WHERE Shopify_Record_Id__c = '12345678'];
        System.assertEquals(1, maps.size());
        System.assertEquals(contacts[0].Id, maps[0].Salesforce_Record_Id__c);
    }

    @isTest
    static void testWebhookDelete() {
        Connection__c conn = [SELECT Id FROM Connection__c LIMIT 1];
        
        Workflow__c wf = new Workflow__c(
            Name = 'Contact ↔ Customer',
            Trigger_App__c = 'Shopify',
            Action_App__c = 'Salesforce',
            Status__c = 'Active',
            Config_JSON__c = '[{"sfField":"FirstName","shopifyField":"first_name"},{"sfField":"LastName","shopifyField":"last_name"},{"sfField":"Email","shopifyField":"email"}]',
            Object_Name__c = 'Contact',
            Connection__c = conn.Id,
            Trigger_Type__c = 'Record Deletion'
        );
        insert wf;

        Contact c = new Contact(
            FirstName = 'Webhook',
            LastName = 'Delete',
            Email = 'webhook.delete@example.com'
        );
        
        SyncForceTriggerHandler.isTriggerDisabled = true;
        insert c;

        Shopify_Mapping__c mapRec = new Shopify_Mapping__c(
            Salesforce_Record_Id__c = String.valueOf(c.Id),
            Shopify_Record_Id__c = '87654321',
            Shopify_Object_Type__c = 'Customer',
            Connection__c = conn.Id
        );
        insert mapRec;
        SyncForceTriggerHandler.isTriggerDisabled = false;

        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/ShopifyWebhook';
        req.httpMethod = 'POST';
        req.headers.put('X-Shopify-Topic', 'customers/delete');
        req.requestBody = Blob.valueOf('{"id": 87654321}');

        RestContext.request = req;
        RestContext.response = res;

        Test.startTest();
        ShopifyWebhookListener.handleWebhook();
        Test.stopTest();

        System.assertEquals(200, res.statusCode);

        // Verify Contact is deleted in Salesforce
        List<Contact> contacts = [SELECT Id FROM Contact WHERE Id = :c.Id];
        System.assertEquals(0, contacts.size(), 'Contact should be deleted');
    }

    @isTest
    static void testDeleteConnectionCleanups() {
        Connection__c conn = [SELECT Id FROM Connection__c LIMIT 1];
        
        Workflow__c wf = new Workflow__c(
            Name = 'Contact ↔ Customer',
            Trigger_App__c = 'Shopify',
            Action_App__c = 'Salesforce',
            Status__c = 'Active',
            Config_JSON__c = '[{"sfField":"FirstName","shopifyField":"first_name"}]',
            Object_Name__c = 'Contact',
            Connection__c = conn.Id,
            Trigger_Type__c = 'Record Creation'
        );
        insert wf;

        Shopify_Mapping__c mapRec = new Shopify_Mapping__c(
            Salesforce_Record_Id__c = '003000000000000AAA',
            Shopify_Record_Id__c = '87654321',
            Shopify_Object_Type__c = 'Customer',
            Connection__c = conn.Id
        );
        insert mapRec;

        Test.startTest();
        SyncForceController.deleteConnection(conn.Id);
        Test.stopTest();

        System.assertEquals(0, [SELECT Count() FROM Connection__c WHERE Id = :conn.Id]);
        System.assertEquals(0, [SELECT Count() FROM Workflow__c WHERE Connection__c = :conn.Id]);
        System.assertEquals(0, [SELECT Count() FROM Shopify_Mapping__c WHERE Connection__c = :conn.Id]);
    }
}
