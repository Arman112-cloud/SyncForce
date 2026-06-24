@isTest
public class JiraTaskSyncTest {

    public class JiraTaskSyncMock implements HttpCalloutMock {
        public HTTPResponse respond(HTTPRequest req) {
            String endpoint = req.getEndpoint();
            String method = req.getMethod();
            System.debug('MOCK CALL: ' + method + ' ' + endpoint);
            
            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            
            if (endpoint.contains('/oauth/token')) {
                res.setStatusCode(200);
                res.setBody('{"access_token":"new_mock_token","refresh_token":"new_mock_refresh_token"}');
            } else if (endpoint.contains('/transitions')) {
                if (method == 'GET') {
                    res.setStatusCode(200);
                    res.setBody('{"transitions":[{"id":"31","name":"Done","to":{"name":"Done"}},{"id":"11","name":"In Progress","to":{"name":"In Progress"}}]}');
                } else {
                    res.setStatusCode(204);
                }
            } else if (endpoint.contains('/issue/')) {
                res.setStatusCode(204);
            } else if (endpoint.contains('/issue')) {
                res.setStatusCode(201);
                res.setBody('{"id":"10001","key":"KAN-123","self":"https://mock.atlassian.net/rest/api/3/issue/10001"}');
            } else if (endpoint.contains('/search')) {
                res.setStatusCode(200);
                res.setBody('{"issues":[{"key":"KAN-123","fields":{"summary":"Mock Jira Issue","description":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"Mock description text"}]}]},"status":{"name":"Done"},"priority":{"name":"High"}}}]}');
            } else {
                res.setStatusCode(200);
                res.setBody('{}');
            }
            return res;
        }
    }

    private class RefreshFailureMock implements HttpCalloutMock {
        public HTTPResponse respond(HTTPRequest req) {
            HttpResponse res = new HttpResponse();
            if (req.getEndpoint().contains('/oauth/token')) {
                res.setStatusCode(400);
                res.setBody('{"error":"invalid_grant"}');
            } else {
                res.setStatusCode(401);
                res.setBody('Unauthorized');
            }
            return res;
        }
    }

    @testSetup
    static void setup() {
        // Create active connection for Jira
        Connection__c conn = new Connection__c(
            Name = 'Jira - Test Site',
            Type__c = 'Jira',
            Status__c = 'Active',
            Token__c = 'initial_mock_token',
            Refresh_Token__c = 'initial_mock_refresh_token',
            Instance_URL__c = '59cc83eb-15df-43eb-a37f-c61f7a4614d4',
            Account_Email__c = 'jira-test@example.com'
        );
        insert conn;
    }

    @isTest
    static void testInsertTask() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        Test.startTest();
        Task t = new Task(
            Subject = 'Test Insert Task Subject',
            Description = 'Insert task description',
            Priority = 'High',
            Status = 'Not Started'
        );
        insert t;
        Test.stopTest();

        // Verify Jira_Issue__c mapping record was created
        List<Jira_Issue__c> mappings = [SELECT Id, Jira_Issue_Key__c, SF_Record_Id__c, Status__c, Priority__c FROM Jira_Issue__c];
        System.debug('testInsertTask Mappings: ' + mappings);
        System.assertEquals(1, mappings.size(), 'Mapping record should have been created');
        System.assertEquals('KAN-123', mappings[0].Jira_Issue_Key__c);
        System.assertEquals(t.Id, mappings[0].SF_Record_Id__c);
    }

    @isTest
    static void testDirectSync() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        Task t = new Task(
            Subject = 'Direct Sync Task',
            Description = 'Direct sync description',
            Priority = 'High',
            Status = 'Not Started'
        );
        
        JiraTaskSyncHandler.isTriggerDisabled = true;
        insert t;
        JiraTaskSyncHandler.isTriggerDisabled = false;
        
        Test.startTest();
        JiraTaskSyncHandler.syncTasksToJiraSync(new List<Id>{t.Id});
        Test.stopTest();
        
        List<Jira_Issue__c> mappings = [SELECT Id, Jira_Issue_Key__c, SF_Record_Id__c FROM Jira_Issue__c];
        System.debug('testDirectSync Mappings: ' + mappings);
        System.assertEquals(1, mappings.size(), 'Mapping should be created via direct sync call');
    }

    @isTest
    static void testUpdateTask() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        Connection__c conn = [SELECT Id FROM Connection__c WHERE Type__c = 'Jira' LIMIT 1];
        
        // Setup initial task and mapping
        Task t = new Task(
            Subject = 'Original Subject',
            Description = 'Original Description',
            Priority = 'Normal',
            Status = 'Not Started'
        );
        
        // Disable trigger to manually create task & mapping
        JiraTaskSyncHandler.isTriggerDisabled = true;
        insert t;
        
        Jira_Issue__c mapping = new Jira_Issue__c(
            Jira_Issue_Key__c = 'KAN-123',
            Summary__c = t.Subject,
            Description__c = t.Description,
            Status__c = t.Status,
            Priority__c = t.Priority,
            Issue_Type__c = 'Task',
            Project_Key__c = 'KAN',
            SF_Record_Id__c = t.Id,
            Connection_Id__c = conn.Id
        );
        insert mapping;
        JiraTaskSyncHandler.isTriggerDisabled = false;

        Test.startTest();
        t.Subject = 'Updated Subject';
        t.Description = 'Updated Description';
        t.Priority = 'High';
        t.Status = 'In Progress';
        update t;
        Test.stopTest();

        // Verify mapping record got updated
        Jira_Issue__c updatedMapping = [SELECT Summary__c, Description__c, Status__c, Priority__c FROM Jira_Issue__c WHERE Id = :mapping.Id];
        System.assertEquals('Updated Subject', updatedMapping.Summary__c);
        System.assertEquals('Updated Description', updatedMapping.Description__c);
        System.assertEquals('In Progress', updatedMapping.Status__c);
        System.assertEquals('High', updatedMapping.Priority__c);
    }

    @isTest
    static void testDeleteTask() {
        Connection__c conn = [SELECT Id FROM Connection__c WHERE Type__c = 'Jira' LIMIT 1];
        
        Task t = new Task(
            Subject = 'ToDelete Subject',
            Priority = 'Normal',
            Status = 'Not Started'
        );
        
        JiraTaskSyncHandler.isTriggerDisabled = true;
        insert t;
        
        Jira_Issue__c mapping = new Jira_Issue__c(
            Jira_Issue_Key__c = 'KAN-123',
            Summary__c = t.Subject,
            Status__c = t.Status,
            Priority__c = t.Priority,
            Issue_Type__c = 'Task',
            Project_Key__c = 'KAN',
            SF_Record_Id__c = t.Id,
            Connection_Id__c = conn.Id
        );
        insert mapping;
        JiraTaskSyncHandler.isTriggerDisabled = false;

        Test.startTest();
        delete t;
        Test.stopTest();

        // Verify mapping record is deleted
        List<Jira_Issue__c> mappings = [SELECT Id FROM Jira_Issue__c WHERE Id = :mapping.Id];
        System.assertEquals(0, mappings.size(), 'Mapping record should have been deleted');
    }

    @isTest
    static void testSchedulerSync() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        Test.startTest();
        String result = JiraTaskSyncScheduler.runSyncNow();
        System.assert(result.contains('Sync job queued'), 'Should return queued job message');
        Test.stopTest();
        
        // Verify Task and mapping upserted from mock search response
        List<Task> tasks = [SELECT Subject, Description, Status, Priority FROM Task];
        System.assertEquals(1, tasks.size());
        System.assertEquals('Mock Jira Issue', tasks[0].Subject);
        System.assertEquals('Mock description text', tasks[0].Description);
        System.assertEquals('Completed', tasks[0].Status); // Done maps to Completed
        System.assertEquals('High', tasks[0].Priority);
    }

    @isTest
    static void testSchedulerExecute() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        Test.startTest();
        // Fire schedulable directly
        JiraTaskSyncScheduler sched = new JiraTaskSyncScheduler();
        System.schedule('Test Jira Poller', '0 0 * * * ?', sched);
        Test.stopTest();
    }

    @isTest
    static void testWebhookListener() {
        Test.setMock(HttpCalloutMock.class, new JiraTaskSyncMock());
        
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/JiraWebhook';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{' +
            '"webhookEvent": "jira:issue_updated",' +
            '"issue": {' +
                '"key": "KAN-123",' +
                '"fields": {' +
                    '"summary": "Webhook Updated Subject",' +
                    '"description": {' +
                        '"type": "doc",' +
                        '"version": 1,' +
                        '"content": [{' +
                            '"type": "paragraph",' +
                            '"content": [{' +
                                '"type": "text",' +
                                '"text": "Webhook description"' +
                            '}]' +
                        '}]' +
                    '},' +
                    '"status": {"name": "In Progress"},' +
                    '"priority": {"name": "Low"}' +
                '}' +
            '}' +
        '}');
        
        RestContext.request = req;
        RestContext.response = res;
        
        Test.startTest();
        JiraWebhookListener.handleWebhook();
        Test.stopTest();
        
        System.assertEquals(200, res.statusCode);
        
        // Check task updated/created
        List<Task> tasks = [SELECT Subject, Description, Status, Priority FROM Task];
        System.assertEquals(1, tasks.size());
        System.assertEquals('Webhook Updated Subject', tasks[0].Subject);
        System.assertEquals('Webhook description', tasks[0].Description);
        System.assertEquals('In Progress', tasks[0].Status);
        System.assertEquals('Low', tasks[0].Priority);
    }

    @isTest
    static void testWebhookListenerEmpty() {
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/JiraWebhook';
        req.httpMethod = 'POST';
        req.requestBody = null;
        
        RestContext.request = req;
        RestContext.response = res;
        
        Test.startTest();
        JiraWebhookListener.handleWebhook();
        Test.stopTest();
        
        System.assertEquals(400, res.statusCode);
    }

    @isTest
    static void testWebhookListenerInvalid() {
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/JiraWebhook';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{"webhookEvent": "jira:issue_updated"}'); // missing issue
        
        RestContext.request = req;
        RestContext.response = res;
        
        Test.startTest();
        JiraWebhookListener.handleWebhook();
        Test.stopTest();
        
        System.assertEquals(200, res.statusCode);
        System.assert(res.responseBody.toString().contains('no issue payload found'));
    }

    @isTest
    static void testWebhookListenerMissingFields() {
        RestRequest req = new RestRequest();
        RestResponse res = new RestResponse();
        req.requestURI = '/services/apexrest/JiraWebhook';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf('{"webhookEvent": "jira:issue_updated", "issue": {"key": "KAN-123"}}'); // missing fields
        
        RestContext.request = req;
        RestContext.response = res;
        
        Test.startTest();
        JiraWebhookListener.handleWebhook();
        Test.stopTest();
        
        System.assertEquals(200, res.statusCode);
        System.assert(res.responseBody.toString().contains('fields missing'));
    }

    @isTest
    static void testPriorityAndStatusMappings() {
        // Priorities
        System.assertEquals('High', JiraTaskSyncHandler.mapPriorityToJira('High'));
        System.assertEquals('Low', JiraTaskSyncHandler.mapPriorityToJira('Low'));
        System.assertEquals('Medium', JiraTaskSyncHandler.mapPriorityToJira('Normal'));
        System.assertEquals('Medium', JiraTaskSyncHandler.mapPriorityToJira('Other'));
        
        System.assertEquals('High', JiraTaskSyncHandler.mapPriorityToSF('Highest'));
        System.assertEquals('High', JiraTaskSyncHandler.mapPriorityToSF('High'));
        System.assertEquals('Low', JiraTaskSyncHandler.mapPriorityToSF('Lowest'));
        System.assertEquals('Low', JiraTaskSyncHandler.mapPriorityToSF('Low'));
        System.assertEquals('Normal', JiraTaskSyncHandler.mapPriorityToSF('Medium'));
        
        // Statuses
        System.assertEquals('Done', JiraTaskSyncHandler.mapStatusToJira('Completed'));
        System.assertEquals('In Progress', JiraTaskSyncHandler.mapStatusToJira('In Progress'));
        System.assertEquals('To Do', JiraTaskSyncHandler.mapStatusToJira('Not Started'));
        
        System.assertEquals('Completed', JiraTaskSyncHandler.mapStatusToSF('Done'));
        System.assertEquals('Completed', JiraTaskSyncHandler.mapStatusToSF('Closed'));
        System.assertEquals('Completed', JiraTaskSyncHandler.mapStatusToSF('Resolved'));
        System.assertEquals('In Progress', JiraTaskSyncHandler.mapStatusToSF('In Progress'));
        System.assertEquals('Not Started', JiraTaskSyncHandler.mapStatusToSF('To Do'));
        System.assertEquals('Not Started', JiraTaskSyncHandler.mapStatusToSF('Open'));
    }

    @isTest
    static void testTokenRefreshException() {
        Connection__c conn = [SELECT Id FROM Connection__c WHERE Type__c = 'Jira' LIMIT 1];
        conn.Refresh_Token__c = 'real_refresh_token';
        update conn;
        
        Test.setMock(HttpCalloutMock.class, new RefreshFailureMock());
        
        Test.startTest();
        Task t = new Task(Subject = 'Test Task Refresh Failure', Status = 'Not Started');
        JiraTaskSyncHandler.isTriggerDisabled = true;
        insert t;
        JiraTaskSyncHandler.isTriggerDisabled = false;
        
        JiraTaskSyncHandler.syncTasksToJira(new List<Id>{t.Id});
        Test.stopTest();
        
        List<Jira_Issue__c> mappings = [SELECT Id FROM Jira_Issue__c];
        System.assertEquals(0, mappings.size());
    }
}