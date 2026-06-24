@RestResource(urlMapping='/JiraWebhook/*')
global class JiraWebhookListener {
    
    @HttpPost
    global static void handleWebhook() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;
        
        if (req == null || req.requestBody == null) {
            res.statusCode = 400;
            res.responseBody = Blob.valueOf('Empty request body');
            return;
        }
        
        try {
            String jsonStr = req.requestBody.toString();
            Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(jsonStr);
            
            String webhookEvent = (String) payload.get('webhookEvent');
            Map<String, Object> issue = (Map<String, Object>) payload.get('issue');
            if (issue == null) {
                res.statusCode = 200;
                res.responseBody = Blob.valueOf('Webhook received, but no issue payload found.');
                return;
            }
            
            String issueKey = (String) issue.get('key');
            Map<String, Object> fields = (Map<String, Object>) issue.get('fields');
            if (fields == null) {
                res.statusCode = 200;
                res.responseBody = Blob.valueOf('Webhook received, but fields missing.');
                return;
            }
            
            // Extract attributes
            String summary = (String) fields.get('summary');
            Object descObj = fields.get('description');
            String descText = adfToText(descObj);
            
            Map<String, Object> statusObj = (Map<String, Object>) fields.get('status');
            String statusName = statusObj != null ? (String) statusObj.get('name') : 'To Do';
            
            Map<String, Object> priorityObj = (Map<String, Object>) fields.get('priority');
            String priorityName = priorityObj != null ? (String) priorityObj.get('name') : 'Medium';
            
            String sfStatus = JiraTaskSyncHandler.mapStatusToSF(statusName);
            String sfPriority = JiraTaskSyncHandler.mapPriorityToSF(priorityName);
            
            // Find Active Connection
            List<Connection__c> conns = [
                SELECT Id FROM Connection__c 
                WHERE Type__c = 'Jira' AND Status__c = 'Active' 
                ORDER BY LastModifiedDate DESC LIMIT 1
            ];
            Id connectionId = !conns.isEmpty() ? conns[0].Id : null;
            
            // Query existing mapping
            List<Jira_Issue__c> mappings = [
                SELECT Id, SF_Record_Id__c 
                FROM Jira_Issue__c 
                WHERE Jira_Issue_Key__c = :issueKey 
                LIMIT 1
            ];
            
            Task t;
            Jira_Issue__c mapping;
            
            if (!mappings.isEmpty()) {
                mapping = mappings[0];
                if (String.isNotBlank(mapping.SF_Record_Id__c)) {
                    List<Task> existingTasks = [SELECT Id FROM Task WHERE Id = :mapping.SF_Record_Id__c LIMIT 1];
                    if (!existingTasks.isEmpty()) {
                        t = existingTasks[0];
                        t.Subject = summary;
                        t.Description = descText;
                        t.Status = sfStatus;
                        t.Priority = sfPriority;
                    }
                }
            }
            
            // If task doesn't exist, create it (inbound created in Jira)
            if (t == null) {
                t = new Task(
                    Subject = summary,
                    Description = descText,
                    Status = sfStatus,
                    Priority = sfPriority
                );
            }
            
            // Perform DML operations
            JiraTaskSyncHandler.isTriggerDisabled = true;
            upsert t;
            JiraTaskSyncHandler.isTriggerDisabled = false;
            
            // Retrieve dynamic configuration or payload values
            JiraTaskSyncHandler.TaskSyncConfig config = JiraTaskSyncHandler.getActiveTaskSyncConfig();
            String projKey = config.isActive ? config.projectKey : 'KAN';
            String issType = config.isActive ? config.issueType : 'Task';
            
            Map<String, Object> projObj = fields != null ? (Map<String, Object>) fields.get('project') : null;
            if (projObj != null && String.isNotBlank((String) projObj.get('key'))) {
                projKey = (String) projObj.get('key');
            } else if (String.isNotBlank(issueKey) && issueKey.contains('-')) {
                String parsedKey = issueKey.substringBefore('-');
                if (String.isNotBlank(parsedKey)) {
                    projKey = parsedKey;
                }
            }
            
            Map<String, Object> issTypeObj = fields != null ? (Map<String, Object>) fields.get('issuetype') : null;
            if (issTypeObj != null && String.isNotBlank((String) issTypeObj.get('name'))) {
                issType = (String) issTypeObj.get('name');
            }
            
            // Upsert mapping record
            if (mapping == null) {
                mapping = new Jira_Issue__c(
                    Jira_Issue_Key__c = issueKey,
                    Summary__c = summary.length() > 255 ? summary.substring(0, 255) : summary,
                    Description__c = descText,
                    Status__c = sfStatus,
                    Priority__c = sfPriority,
                    Issue_Type__c = issType,
                    Project_Key__c = projKey,
                    Jira_URL__c = 'https://your-domain.atlassian.net/browse/' + issueKey,
                    SF_Record_Id__c = t.Id,
                    Connection_Id__c = connectionId
                );
            } else {
                mapping.Summary__c = summary.length() > 255 ? summary.substring(0, 255) : summary;
                mapping.Description__c = descText;
                mapping.Status__c = sfStatus;
                mapping.Priority__c = sfPriority;
                mapping.SF_Record_Id__c = t.Id;
            }
            upsert mapping;
            
            res.statusCode = 200;
            res.responseBody = Blob.valueOf('Success. Synced issue ' + issueKey + ' to Task ' + t.Id);
        } catch (Exception e) {
            res.statusCode = 500;
            res.responseBody = Blob.valueOf('Webhook error: ' + e.getMessage() + '\n' + e.getStackTraceString());
            System.debug('SyncForce Webhook Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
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
            System.debug('SyncForce Webhook ADF Parse Error: ' + e.getMessage());
            return '';
        }
    }
}