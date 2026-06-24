public with sharing class JiraTaskSyncScheduler implements Schedulable {
    
    // Schedulable entry point
    public void execute(SchedulableContext sc) {
        JiraTaskSyncHandler.TaskSyncConfig config = JiraTaskSyncHandler.getActiveTaskSyncConfig();
        if (config.isActive) {
            System.enqueueJob(new JiraTaskSyncQueueable('project = ' + config.projectKey + ' AND updated >= -2h'));
        } else {
            System.debug('SyncForce: Task Sync is not active. Polling skipped.');
        }
    }
    
    @AuraEnabled
    public static String runSyncNow() {
        try {
            JiraTaskSyncHandler.TaskSyncConfig config = JiraTaskSyncHandler.getActiveTaskSyncConfig();
            if (!config.isActive) {
                throw new AuraHandledException('Task Sync is not active. Please activate the Task-to-Jira workflow in the dashboard first.');
            }
            Id jobId = System.enqueueJob(new JiraTaskSyncQueueable('project = ' + config.projectKey));
            return 'Sync job queued with ID: ' + jobId;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to start sync: ' + e.getMessage());
        }
    }
    
    public static void syncIssuesFromJira(String Jql) {
        JiraTaskSyncHandler.TaskSyncConfig config = JiraTaskSyncHandler.getActiveTaskSyncConfig();
        String projKey = config.isActive ? config.projectKey : 'KAN';
        String issType = config.isActive ? config.issueType : 'Task';

        List<Connection__c> conns = [
            SELECT Id, Token__c, Refresh_Token__c, Instance_URL__c 
            FROM Connection__c 
            WHERE Type__c = 'Jira' AND Status__c = 'Active' 
            ORDER BY LastModifiedDate DESC LIMIT 1
        ];
        if (conns.isEmpty()) return;
        Connection__c conn = conns[0];
        
        String cloudId = conn.Instance_URL__c;
        String authHeader = 'Bearer ' + conn.Token__c;
        String endpoint = 'https://api.atlassian.com/ex/jira/' + cloudId + '/rest/api/3/search?jql=' + EncodingUtil.urlEncode(Jql, 'UTF-8') + '&maxResults=50';
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('GET');
        req.setHeader('Authorization', authHeader);
        req.setHeader('Accept', 'application/json');
        req.setTimeout(20000);
        
        HttpResponse res = new Http().send(req);
        
        if (res.getStatusCode() == 401 && String.isNotBlank(conn.Refresh_Token__c) && !conn.Refresh_Token__c.startsWith('mock_')) {
            try {
                String newToken = JiraService.refreshJiraToken(conn.Id);
                req.setHeader('Authorization', 'Bearer ' + newToken);
                res = new Http().send(req);
            } catch (Exception e) {
                System.debug('SyncForce: Token refresh failed inside scheduler: ' + e.getMessage());
            }
        }
        
        if (res.getStatusCode() == 200) {
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            List<Object> issues = (List<Object>) body.get('issues');
            if (issues == null || issues.isEmpty()) return;
            
            // Map Jira issue keys to mapping records
            Set<String> issueKeys = new Set<String>();
            for (Object issObj : issues) {
                Map<String, Object> iss = (Map<String, Object>) issObj;
                issueKeys.add((String) iss.get('key'));
            }
            
            List<Jira_Issue__c> existingMappings = [
                SELECT Id, Jira_Issue_Key__c, SF_Record_Id__c 
                FROM Jira_Issue__c 
                WHERE Jira_Issue_Key__c IN :issueKeys
            ];
            
            Map<String, Jira_Issue__c> keyToMapping = new Map<String, Jira_Issue__c>();
            Set<Id> taskIds = new Set<Id>();
            for (Jira_Issue__c jm : existingMappings) {
                keyToMapping.put(jm.Jira_Issue_Key__c, jm);
                if (String.isNotBlank(jm.SF_Record_Id__c)) {
                    try {
                        taskIds.add((Id) jm.SF_Record_Id__c);
                    } catch (Exception e) {}
                }
            }
            
            Map<Id, Task> taskMap = new Map<Id, Task>([SELECT Id, Subject, Description, Status, Priority FROM Task WHERE Id IN :taskIds]);
            
            List<Task> tasksToUpsert = new List<Task>();
            List<Jira_Issue__c> mappingsToUpsert = new List<Jira_Issue__c>();
            
            for (Object issObj : issues) {
                Map<String, Object> iss = (Map<String, Object>) issObj;
                String key = (String) iss.get('key');
                Map<String, Object> fields = (Map<String, Object>) iss.get('fields');
                if (fields == null) continue;
                
                String summary = (String) fields.get('summary');
                Object descObj = fields.get('description');
                String descText = adfToText(descObj);
                
                Map<String, Object> statusObj = (Map<String, Object>) fields.get('status');
                String statusName = statusObj != null ? (String) statusObj.get('name') : 'To Do';
                
                Map<String, Object> priorityObj = (Map<String, Object>) fields.get('priority');
                String priorityName = priorityObj != null ? (String) priorityObj.get('name') : 'Medium';
                
                String sfStatus = JiraTaskSyncHandler.mapStatusToSF(statusName);
                String sfPriority = JiraTaskSyncHandler.mapPriorityToSF(priorityName);
                
                Jira_Issue__c mapping = keyToMapping.get(key);
                Task t;
                
                if (mapping != null && String.isNotBlank(mapping.SF_Record_Id__c) && taskMap.containsKey((Id) mapping.SF_Record_Id__c)) {
                    t = taskMap.get((Id) mapping.SF_Record_Id__c);
                    t.Subject = summary;
                    t.Description = descText;
                    t.Status = sfStatus;
                    t.Priority = sfPriority;
                } else {
                    t = new Task(
                        Subject = summary,
                        Description = descText,
                        Status = sfStatus,
                        Priority = sfPriority
                    );
                }
                tasksToUpsert.add(t);
            }
            
            // Upsert Tasks (turn off Task triggers to avoid loopback)
            if (!tasksToUpsert.isEmpty()) {
                JiraTaskSyncHandler.isTriggerDisabled = true;
                upsert tasksToUpsert;
                JiraTaskSyncHandler.isTriggerDisabled = false;
            }
            
            // Post-process: insert/update mapping records
            Integer i = 0;
            for (Object issObj : issues) {
                Map<String, Object> iss = (Map<String, Object>) issObj;
                String key = (String) iss.get('key');
                Map<String, Object> fields = (Map<String, Object>) iss.get('fields');
                
                String summary = (String) fields.get('summary');
                Object descObj = fields.get('description');
                String descText = adfToText(descObj);
                Map<String, Object> statusObj = (Map<String, Object>) fields.get('status');
                String statusName = statusObj != null ? (String) statusObj.get('name') : 'To Do';
                Map<String, Object> priorityObj = (Map<String, Object>) fields.get('priority');
                String priorityName = priorityObj != null ? (String) priorityObj.get('name') : 'Medium';
                
                Task finalTask = tasksToUpsert[i];
                Jira_Issue__c mapping = keyToMapping.get(key);
                
                if (mapping == null) {
                    mapping = new Jira_Issue__c(
                        Jira_Issue_Key__c = key,
                        Summary__c = summary.length() > 255 ? summary.substring(0, 255) : summary,
                        Description__c = descText,
                        Status__c = finalTask.Status,
                        Priority__c = finalTask.Priority,
                        Issue_Type__c = issType,
                        Project_Key__c = projKey,
                        Jira_URL__c = 'https://your-domain.atlassian.net/browse/' + key,
                        SF_Record_Id__c = finalTask.Id,
                        Connection_Id__c = conn.Id
                    );
                } else {
                    mapping.Summary__c = summary.length() > 255 ? summary.substring(0, 255) : summary;
                    mapping.Description__c = descText;
                    mapping.Status__c = finalTask.Status;
                    mapping.Priority__c = finalTask.Priority;
                    mapping.SF_Record_Id__c = finalTask.Id;
                }
                mappingsToUpsert.add(mapping);
                i++;
            }
            
            if (!mappingsToUpsert.isEmpty()) {
                upsert mappingsToUpsert;
            }
            
            System.debug('SyncForce: Synced ' + issues.size() + ' issues from Jira.');
        } else {
            System.debug('SyncForce: Failed to poll Jira issues. Status=' + res.getStatusCode() + ' Body=' + res.getBody());
        }
    }
    
    // Helper to translate Jira ADF description to Salesforce text
    private static String adfToText(Object descriptionObj) {
        if (descriptionObj == null) return '';
        if (descriptionObj instanceof String) return (String) descriptionObj;
        
        try {
            Map<String, Object> adf = (Map<String, Object>) descriptionObj;
            List<Object> content = (List<Object>) adf.get('content');
            if (content == null) return '';
            
            String plainText = '';
            for (Object blockObj : content) {
                Map<String, Object> block = (Map<String, Object>) blockObj;
                List<Object> innerContent = (List<Object>) block.get('content');
                if (innerContent == null) continue;
                
                String lineText = '';
                for (Object nodeObj : innerContent) {
                    Map<String, Object> node = (Map<String, Object>) nodeObj;
                    if (node.get('type') == 'text') {
                        lineText += (String) node.get('text');
                    }
                }
                plainText += lineText + '\n';
            }
            return plainText.trim();
        } catch (Exception e) {
            System.debug('SyncForce: Failed to parse description ADF: ' + e.getMessage());
            return '';
        }
    }
}