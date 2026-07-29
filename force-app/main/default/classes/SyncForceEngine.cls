public with sharing class SyncForceEngine {
    
    public static Map<Id, Connection__c> connectionsToUpdate = new Map<Id, Connection__c>();
    public static Map<Id, SObject> recordsToUpdateMap = new Map<Id, SObject>();
    public static List<Execution_Log__c> logsToInsert = new List<Execution_Log__c>();
    public static List<Jira_Issue__c> jiraIssuesToInsert = new List<Jira_Issue__c>();

    @future(callout=true)
    public static void executeWorkflow(Id workflowId, Id recordId) {
        executeWorkflow(workflowId, recordId, null);
    }

    @future(callout=true)
    public static void executeWorkflow(Id workflowId, Id recordId, Id fileId) {
        executeWorkflowInternal(workflowId, recordId, fileId);
    }

    @future(callout=true)
    public static void initialSync(Id workflowId, List<Id> recordIds) {
        for (Id recordId : recordIds) {
            executeWorkflowInternal(workflowId, recordId, null);
        }
    }

    private static void executeWorkflowInternal(Id workflowId, Id recordId, Id fileId) {
        Workflow__c wf = [SELECT Id, Status__c, Condition_Logic__c, Connection__c, Trigger_App__c, Config_JSON__c, Object_Name__c, Trigger_Type__c, Name,
                         (SELECT Id, Action_Type__c, Payload_Template__c FROM Workflow_Steps__r) 
                         FROM Workflow__c WHERE Id = :workflowId LIMIT 1];
        
        if (wf.Status__c != 'Active') {
            return;
        }

        // Evaluate Condition if present
        if (String.isNotBlank(wf.Condition_Logic__c)) {
            if (!evaluateCondition(wf.Condition_Logic__c, recordId)) {
                return; // Criteria not met
            }
        }
        
        Connection__c slackConn;
        Connection__c gdConn;
        
        for (Workflow_Step__c step : wf.Workflow_Steps__r) {
            if (step.Action_Type__c == 'Slack Message' || step.Action_Type__c == 'Slack DM') {
                try {
                    if (slackConn == null) {
                        slackConn = [SELECT Token__c, Refresh_Token__c FROM Connection__c WHERE Type__c = 'Slack' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
                    }
                    String activeToken = slackConn.Token__c;
                    sendSlackMessage(step, recordId, activeToken);
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            } else if (step.Action_Type__c == 'Slack Invite') {
                try {
                    if (slackConn == null) {
                        slackConn = [SELECT Token__c, Refresh_Token__c FROM Connection__c WHERE Type__c = 'Slack' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
                    }
                    String activeToken = slackConn.Token__c;
                    inviteUserToSlackChannel(step, recordId, activeToken);
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            } else if (step.Action_Type__c == 'Google Drive Create Folder') {
                try {
                    if (gdConn == null) {
                        gdConn = [SELECT Id, Token__c, Refresh_Token__c FROM Connection__c WHERE Type__c = 'Google Drive' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
                    }
                    String activeToken = gdConn.Token__c;
                    try {
                        createGoogleDriveFolder(step, recordId, activeToken);
                    } catch (CalloutException ce) {
                        if (ce.getMessage().contains('Status=401') && String.isNotBlank(gdConn.Refresh_Token__c)) {
                            System.debug('SyncForce: Google Drive access token expired. Refreshing token...');
                            activeToken = refreshGoogleDriveToken(gdConn.Id);
                            createGoogleDriveFolder(step, recordId, activeToken);
                        } else {
                            throw ce;
                        }
                    }
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            } else if (step.Action_Type__c == 'Google Drive Upload File') {
                try {
                    if (gdConn == null) {
                        gdConn = [SELECT Id, Token__c, Refresh_Token__c FROM Connection__c WHERE Type__c = 'Google Drive' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
                    }
                    String activeToken = gdConn.Token__c;
                    try {
                        uploadFileToGoogleDrive(step, recordId, fileId, activeToken);
                    } catch (CalloutException ce) {
                        if (ce.getMessage().contains('Status=401') && String.isNotBlank(gdConn.Refresh_Token__c)) {
                            System.debug('SyncForce: Google Drive access token expired. Refreshing token...');
                            activeToken = refreshGoogleDriveToken(gdConn.Id);
                            uploadFileToGoogleDrive(step, recordId, fileId, activeToken);
                        } else {
                            throw ce;
                        }
                    }
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            } else if (step.Action_Type__c == 'Jira Issue') {
                try {
                    createJiraIssue(step, recordId, wf.Connection__c);
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            } else if (step.Action_Type__c == 'Shopify Create Customer' || step.Action_Type__c == 'Shopify Create Product' || step.Action_Type__c == 'Shopify Create Order') {
                try {
                    if (step.Action_Type__c == 'Shopify Create Customer') {
                        ShopifyIntegrationService.createCustomer(step, recordId, wf.Connection__c);
                    } else if (step.Action_Type__c == 'Shopify Create Product') {
                        ShopifyIntegrationService.createProduct(step, recordId, wf.Connection__c);
                    } else if (step.Action_Type__c == 'Shopify Create Order') {
                        ShopifyIntegrationService.createOrder(step, recordId, wf.Connection__c);
                    }
                    logExecution(workflowId, recordId, 'Success', null);
                } catch (Exception e) {
                    System.debug('SyncForce Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                    logExecution(workflowId, recordId, 'Failed', e.getMessage());
                }
            }
        }

        // Handle Shopify bidirectional sync workflows (no steps, uses Config_JSON__c field mappings)
        if (wf.Trigger_App__c == 'Shopify' && String.isNotBlank(wf.Config_JSON__c)) {
            try {
                syncToShopify(wf, recordId);
                logExecution(workflowId, recordId, 'Success', null);
            } catch (Exception e) {
                System.debug('SyncForce Shopify Sync Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
                logExecution(workflowId, recordId, 'Failed', e.getMessage());
            }
        }

        commitDeferredDml();
    }

    /**
     * Shopify Bidirectional Sync — SF → Shopify
     * Reads Config_JSON__c field mappings from the workflow,
     * queries the Salesforce record, builds a Shopify customer payload,
     * and pushes it to Shopify Admin API.
     */
    private static void syncToShopify(Workflow__c wf, Id recordId) {
        // Parse field mappings from Config_JSON__c
        List<Object> mappings = (List<Object>) JSON.deserializeUntyped(wf.Config_JSON__c);
        if (mappings == null || mappings.isEmpty()) {
            System.debug('SyncForce: No field mappings found for Shopify sync');
            return;
        }

        // Build dynamic SOQL to query the needed SF fields
        Set<String> sfFields = new Set<String>{'Id'};
        List<Map<String, String>> fieldMaps = new List<Map<String, String>>();
        for (Object m : mappings) {
            Map<String, Object> mapping = (Map<String, Object>) m;
            String sfField = (String) mapping.get('sfField');
            String shopifyField = (String) mapping.get('shopifyField');
            if (String.isNotBlank(sfField) && String.isNotBlank(shopifyField)) {
                sfFields.add(sfField);
                fieldMaps.add(new Map<String, String>{
                    'sfField' => sfField,
                    'shopifyField' => shopifyField
                });
            }
        }

        if (fieldMaps.isEmpty()) {
            System.debug('SyncForce: No valid field mappings for Shopify sync');
            return;
        }

        // Query the SF record (using ALL ROWS to ensure deleted records are accessible)
        String objectName = wf.Object_Name__c;
        String fieldList = String.join(new List<String>(sfFields), ', ');
        String soql = 'SELECT ' + fieldList + ' FROM ' + objectName + ' WHERE Id = :recordId LIMIT 1 ALL ROWS';
        List<SObject> records = Database.query(soql);
        if (records.isEmpty()) {
            System.debug('SyncForce: Record not found for Shopify sync: ' + recordId);
            return;
        }
        SObject record = records[0];

        // 1. Handle Record Deletion Workflow Trigger
        if (wf.Trigger_Type__c == 'Record Deletion') {
            List<Shopify_Mapping__c> maps = [
                SELECT Id, Shopify_Record_Id__c, Shopify_Object_Type__c 
                FROM Shopify_Mapping__c 
                WHERE Salesforce_Record_Id__c = :String.valueOf(recordId) 
                LIMIT 1
            ];
            
            String shopifyId = null;
            String shopifyObj = null;
            
            if (!maps.isEmpty()) {
                shopifyId = maps[0].Shopify_Record_Id__c;
                shopifyObj = maps[0].Shopify_Object_Type__c;
            }
            
            // Fallback to email search for Customer if mapping not found
            if (String.isBlank(shopifyId)) {
                String emailField = null;
                for (Map<String, String> fm : fieldMaps) {
                    if (fm.get('shopifyField') == 'email') {
                        emailField = fm.get('sfField');
                        break;
                    }
                }
                if (String.isNotBlank(emailField)) {
                    try {
                        String emailVal = (String) record.get(emailField);
                        if (String.isNotBlank(emailVal)) {
                            shopifyId = searchShopifyCustomerByEmail(wf.Connection__c, emailVal);
                            shopifyObj = 'Customer';
                        }
                    } catch (Exception ex) {
                        System.debug('Error getting email for delete fallback: ' + ex.getMessage());
                    }
                }
            }
            
            if (String.isNotBlank(shopifyId)) {
                deleteShopifyResource(wf.Connection__c, shopifyId, shopifyObj);
                if (!maps.isEmpty()) {
                    delete maps;
                }
            }
            return;
        }

        // Build the Shopify payload based on field mappings
        Map<String, Object> shopifyData = new Map<String, Object>();
        for (Map<String, String> fm : fieldMaps) {
            Object val = record.get(fm.get('sfField'));
            String shopifyField = fm.get('shopifyField');
            // Handle nested Shopify fields like "default_address.city"
            if (shopifyField.contains('.')) {
                List<String> parts = shopifyField.split('\\.');
                if (!shopifyData.containsKey(parts[0])) {
                    shopifyData.put(parts[0], new Map<String, Object>());
                }
                ((Map<String, Object>) shopifyData.get(parts[0])).put(parts[1], val);
            } else {
                shopifyData.put(shopifyField, val);
            }
        }

        // Determine wrapper and path
        String wrapperKey;
        String resourcePath;
        if (wf.Name != null && wf.Name.containsIgnoreCase('Product')) {
            wrapperKey = 'product';
            resourcePath = 'products';
        } else if (wf.Name != null && wf.Name.containsIgnoreCase('Order')) {
            wrapperKey = 'order';
            resourcePath = 'orders';
        } else {
            wrapperKey = 'customer';
            resourcePath = 'customers';
            
            // Validation: Email is required for Shopify Customer
            String emailVal = (String) shopifyData.get('email');
            if (String.isBlank(emailVal)) {
                throw new CalloutException('Required field "Email" is missing. Customer cannot be created because Email is required.');
            }
        }

        // Get Shopify credentials
        ShopifyIntegrationService.ShopifyCredentials creds = ShopifyIntegrationService.getCredentials(wf.Connection__c);
        
        if (creds.authHeader == 'Mock') {
            System.debug('Mock: Shopify Sync — would push ' + JSON.serialize(shopifyData) + ' for record ' + recordId);
            upsertShopifyMapping(wf.Connection__c, recordId, 'mock_shopify_id_' + String.valueOf(recordId), wrapperKey == 'product' ? 'Product' : (wrapperKey == 'order' ? 'Order' : 'Customer'));
            return;
        }

        // Determine URL and Method
        List<Shopify_Mapping__c> maps = [
            SELECT Shopify_Record_Id__c 
            FROM Shopify_Mapping__c 
            WHERE Salesforce_Record_Id__c = :String.valueOf(recordId) 
            LIMIT 1
        ];
        
        String shopifyId = !maps.isEmpty() ? maps[0].Shopify_Record_Id__c : null;
        String method = String.isNotBlank(shopifyId) ? 'PUT' : 'POST';
        String endpoint = creds.shopUrl + '/admin/api/2024-01/' + resourcePath;
        if (String.isNotBlank(shopifyId)) {
            endpoint += '/' + shopifyId + '.json';
        } else {
            endpoint += '.json';
        }
        
        Map<String, Object> payload = new Map<String, Object>{
            wrapperKey => shopifyData
        };

        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod(method);
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(payload));

        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new CalloutException('Shopify Sync Error (' + res.getStatusCode() + '): ' + res.getBody());
        }
        
        // Parse Shopify ID from response and save mapping
        Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        Map<String, Object> resObj = (Map<String, Object>) respMap.get(wrapperKey);
        if (resObj != null && resObj.containsKey('id')) {
            Object idObj = resObj.get('id');
            String actualShopifyId = String.valueOf(idObj);
            upsertShopifyMapping(wf.Connection__c, recordId, actualShopifyId, wrapperKey == 'product' ? 'Product' : (wrapperKey == 'order' ? 'Order' : 'Customer'));
        }
        System.debug('SyncForce: Shopify sync successful: ' + res.getBody());
    }

    public static void upsertShopifyMapping(Id connectionId, Id recordId, String shopifyId, String objectType) {
        List<Shopify_Mapping__c> existing = [
            SELECT Id FROM Shopify_Mapping__c 
            WHERE Salesforce_Record_Id__c = :String.valueOf(recordId) 
            LIMIT 1
        ];
        
        Shopify_Mapping__c m = existing.isEmpty() ? new Shopify_Mapping__c() : existing[0];
        m.Salesforce_Record_Id__c = String.valueOf(recordId);
        m.Shopify_Record_Id__c = shopifyId;
        m.Shopify_Object_Type__c = objectType;
        m.Connection__c = connectionId;
        upsert m;
    }

    public static void deleteShopifyResource(Id connectionId, String shopifyId, String objectType) {
        ShopifyIntegrationService.ShopifyCredentials creds = ShopifyIntegrationService.getCredentials(connectionId);
        if (creds.authHeader == 'Mock') {
            System.debug('Mock: Shopify Resource Deleted ' + shopifyId + ' (' + objectType + ')');
            return;
        }
        
        String resourcePath = 'customers';
        if (objectType == 'Product') {
            resourcePath = 'products';
        } else if (objectType == 'Order') {
            resourcePath = 'orders';
        }
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint(creds.shopUrl + '/admin/api/2024-01/' + resourcePath + '/' + shopifyId + '.json');
        req.setMethod('DELETE');
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Accept', 'application/json');
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 204) {
            throw new CalloutException('Shopify Delete Error (' + res.getStatusCode() + '): ' + res.getBody());
        }
    }
    
    public static String searchShopifyCustomerByEmail(Id connectionId, String email) {
        ShopifyIntegrationService.ShopifyCredentials creds = ShopifyIntegrationService.getCredentials(connectionId);
        if (creds.authHeader == 'Mock') {
            return 'mock_search_customer_id';
        }
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint(creds.shopUrl + '/admin/api/2024-01/customers/search.json?query=email:' + EncodingUtil.urlEncode(email, 'UTF-8'));
        req.setMethod('GET');
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Accept', 'application/json');
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() == 200) {
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            List<Object> customers = (List<Object>) body.get('customers');
            if (customers != null && !customers.isEmpty()) {
                Map<String, Object> firstCust = (Map<String, Object>) customers.get(0);
                return String.valueOf(firstCust.get('id'));
            }
        }
        return null;
    }

    private static Boolean evaluateCondition(String conditionJson, Id recordId) {
        try {
            System.debug('SyncForce: Starting evaluation with JSON: ' + conditionJson);
            Map<String, Object> conditionData = (Map<String, Object>) JSON.deserializeUntyped(conditionJson);
            String reqRaw = (String) conditionData.get('requirement');
            
            // Handle both short (AND) and descriptive labels if any
            String requirement = (reqRaw != null && reqRaw.contains('OR')) ? 'OR' : 'AND';
            List<Object> conditionList = (List<Object>) conditionData.get('conditions');

            if (conditionList == null || conditionList.isEmpty()) {
                System.debug('SyncForce: No conditions found, returning true');
                return true;
            }

            String objName = recordId.getSObjectType().getDescribe().getName();
            Set<String> fieldsToQuery = new Set<String>{'Id'};
            
            for (Object condObj : conditionList) {
                Map<String, Object> cond = (Map<String, Object>) condObj;
                String f = (String) cond.get('field');
                if (String.isNotBlank(f)) fieldsToQuery.add(f);
            }

            String query = 'SELECT ' + String.join(new List<String>(fieldsToQuery), ', ') + ' FROM ' + objName + ' WHERE Id = :recordId LIMIT 1 ALL ROWS';
            System.debug('SyncForce: Running Query: ' + query);
            SObject record = Database.query(query);

            Boolean finalResult = (requirement == 'AND');
            System.debug('SyncForce: Initial Final Result (' + requirement + '): ' + finalResult);

            for (Object condObj : conditionList) {
                Map<String, Object> cond = (Map<String, Object>) condObj;
                String field = (String) cond.get('field');
                String operator = (String) cond.get('operator');
                String value = (String) cond.get('value');

                if (String.isBlank(field) || String.isBlank(operator)) {
                    System.debug('SyncForce: Skipping invalid condition row');
                    continue;
                }

                Object recordVal = record.get(field);
                String recordValStr = recordVal != null ? String.valueOf(recordVal) : '';
                Boolean rowMatch = false;

                System.debug('SyncForce: Comparing ' + field + ' (Value: ' + recordValStr + ') ' + operator + ' ' + value);

                if (operator == 'equals') rowMatch = recordValStr.equalsIgnoreCase(value);
                else if (operator == 'not_equals') rowMatch = !recordValStr.equalsIgnoreCase(value);
                else if (operator == 'contains') rowMatch = recordValStr.toLowerCase().contains(value.toLowerCase());
                else if (operator == 'not_contains') rowMatch = !recordValStr.toLowerCase().contains(value.toLowerCase());
                else if (operator == 'greater_than') rowMatch = Decimal.valueOf(recordValStr) > Decimal.valueOf(value);
                else if (operator == 'less_than') rowMatch = Decimal.valueOf(recordValStr) < Decimal.valueOf(value);

                System.debug('SyncForce: Row Match: ' + rowMatch);

                if (requirement == 'AND') {
                    finalResult = finalResult && rowMatch;
                    if (!finalResult) break; 
                } else {
                    finalResult = finalResult || rowMatch;
                    if (finalResult) break; 
                }
            }
            
            System.debug('SyncForce: Final Evaluation Result: ' + finalResult);
            return finalResult;
        } catch (Exception e) {
            System.debug('SyncForce: Condition Evaluation Error: ' + e.getMessage());
            return true; 
        }
    }

    private static void logExecution(Id workflowId, Id recordId, String status, String errorMsg) {
        Execution_Log__c log = new Execution_Log__c();
        log.Workflow__c = workflowId;
        log.Target_Record_Id__c = recordId;
        log.Status__c = status;
        if (String.isNotBlank(errorMsg)) {
            log.Error_Message__c = errorMsg.left(255);
        }
        logsToInsert.add(log);
    }

    private static void sendSlackMessage(Workflow_Step__c step, Id recordId, String token) {
        Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(step.Payload_Template__c);
        String channel = (String) config.get('channel');
        String template = (String) config.get('message');

        // Dynamic Field Mapping
        String finalMessage = parseTemplate(template, recordId);

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://slack.com/api/chat.postMessage');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        
        Map<String, String> body = new Map<String, String>{
            'channel' => channel,
            'text' => finalMessage
        };
        req.setBody(JSON.serialize(body));

        new Http().send(req);
    }

    public static String parseTemplate(String template, Id recordId) {
        if (String.isBlank(template)) return '';

        String objName = recordId.getSObjectType().getDescribe().getName();
        
        // Robust regex to match {Object.Field} or {{Object.Field}} with optional spaces
        Pattern p = Pattern.compile('\\{+\\s*[a-zA-Z0-9_]+\\.([a-zA-Z0-9_]+)\\s*\\}+');
        Matcher m = p.matcher(template);
        
        Set<String> fieldsToQuery = new Set<String>{'Id'};
        while (m.find()) {
            fieldsToQuery.add(m.group(1));
        }
        
        // Ensure Name fields are handled for Lead/Contact
        if (objName == 'Lead' || objName == 'Contact') {
            fieldsToQuery.add('FirstName');
            fieldsToQuery.add('LastName');
        }

        String query = 'SELECT ' + String.join(new List<String>(fieldsToQuery), ', ') + ' FROM ' + objName + ' WHERE Id = :recordId LIMIT 1 ALL ROWS';
        SObject record = Database.query(query);
        
        String result = template;
        m = p.matcher(template);
        
        while (m.find()) {
            String fullMatch = m.group(0);
            String fieldName = m.group(1);
            
            Object val;
            try {
                val = record.get(fieldName);
                // Handle Name concatenation if Name returns null but components exist
                if (fieldName.equalsIgnoreCase('Name') && val == null && (objName == 'Lead' || objName == 'Contact')) {
                    val = (String)record.get('FirstName') + ' ' + (String)record.get('LastName');
                }
            } catch (Exception e) {
                System.debug('SyncForce: Error getting field ' + fieldName + ': ' + e.getMessage());
                val = '';
            }
            
            String valStr = val != null ? String.valueOf(val).trim() : '';
            result = result.replace(fullMatch, valStr);
        }
        
        System.debug('SyncForce: Final result: ' + result);
        return result;
    }

    private static void inviteUserToSlackChannel(Workflow_Step__c step, Id recordId, String token) {
        Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(step.Payload_Template__c);
        String channel = (String) config.get('channel');
        String emailField = (String) config.get('message'); // the email field name is stored in 'message'
        
        if (String.isBlank(channel)) {
            throw new CalloutException('Slack Invite Error: Channel ID is not configured.');
        }
        if (String.isBlank(emailField)) {
            throw new CalloutException('Slack Invite Error: Email field is not configured.');
        }

        // Dynamically query the record field containing the email address
        String objName = recordId.getSObjectType().getDescribe().getName();
        String query = 'SELECT ' + String.escapeSingleQuotes(emailField) + ' FROM ' + objName + ' WHERE Id = :recordId LIMIT 1';
        SObject record = Database.query(query);
        System.debug('SyncForce Invite: Queried record ' + record);
        
        Object emailVal = record.get(emailField);
        if (emailVal == null || String.isBlank(String.valueOf(emailVal))) {
            throw new CalloutException('Slack Invite Error: Record ' + recordId + ' has blank email in field ' + emailField);
        }
        String email = String.valueOf(emailVal).trim();

        // 1. Join Slack Channel first (so bot is in the channel and can invite others)
        joinSlackChannel(channel, token);

        // 2. Lookup Slack User ID by Email
        String userId = lookupSlackUserIdByEmail(email, token);
        if (String.isBlank(userId)) {
            throw new CalloutException('Slack Invite Error: Could not find Slack user with email ' + email);
        }

        // 3. Invite Slack User to Channel
        inviteUserToChannel(userId, channel, token);
    }

    private static void joinSlackChannel(String channel, String token) {
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://slack.com/api/conversations.join');
            req.setMethod('POST');
            req.setHeader('Authorization', 'Bearer ' + token);
            req.setHeader('Content-Type', 'application/json; charset=utf-8');
            req.setBody(JSON.serialize(new Map<String, String>{ 'channel' => channel }));
            
            HttpResponse res = new Http().send(req);
            System.debug('SyncForce Slack Join Channel Response [' + res.getStatusCode() + ']: ' + res.getBody());
        } catch (Exception e) {
            System.debug('SyncForce Slack Join Channel Exception (Ignored for robustness): ' + e.getMessage());
        }
    }

    private static String lookupSlackUserIdByEmail(String email, String token) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://slack.com/api/users.lookupByEmail?email=' + EncodingUtil.urlEncode(email, 'UTF-8'));
        req.setMethod('GET');
        req.setHeader('Authorization', 'Bearer ' + token);
        
        HttpResponse res = new Http().send(req);
        System.debug('SyncForce Slack Lookup Response [' + res.getStatusCode() + ']: ' + res.getBody());
        
        if (res.getStatusCode() == 200) {
            Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            if (responseMap.get('ok') == true) {
                Map<String, Object> userMap = (Map<String, Object>) responseMap.get('user');
                if (userMap != null) {
                    return (String) userMap.get('id');
                }
                throw new CalloutException('Slack Lookup Error: ok=true but user object was null');
            } else {
                String slackError = (String) responseMap.get('error');
                throw new CalloutException('Slack Lookup API Error: ' + slackError + ' (email=' + email + ')');
            }
        } else {
            throw new CalloutException('Slack Lookup HTTP Error: Status=' + res.getStatusCode() + ' Body=' + res.getBody().left(200));
        }
    }

    private static void inviteUserToChannel(String userId, String channel, String token) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://slack.com/api/conversations.invite');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json; charset=utf-8');
        
        Map<String, String> body = new Map<String, String>{
            'channel' => channel,
            'users' => userId
        };
        req.setBody(JSON.serialize(body));
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() == 200) {
            Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            if (responseMap.get('ok') == true) {
                System.debug('SyncForce Slack Invite: Successfully invited ' + userId + ' to ' + channel);
            } else {
                String error = (String) responseMap.get('error');
                if (error == 'already_in_channel') {
                    System.debug('SyncForce Slack Invite: User ' + userId + ' is already in channel ' + channel + ' (handled gracefully)');
                } else {
                    throw new CalloutException('Slack Invite API Error: ' + error);
                }
            }
        } else {
            throw new CalloutException('Slack Invite HTTP Error: Status ' + res.getStatusCode());
        }
    }

    public static String refreshGoogleDriveToken(Id connectionId) {
        Connection__c conn = [SELECT Token__c, Refresh_Token__c FROM Connection__c WHERE Id = :connectionId LIMIT 1];
        if (String.isBlank(conn.Refresh_Token__c) || conn.Refresh_Token__c.startsWith('mock_')) {
            return conn.Token__c;
        }

        SyncForce_App_Setting__mdt driveSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        if (driveSetting == null) {
            throw new CalloutException('Google Drive configuration is missing in Custom Metadata.');
        }

        String clientId = driveSetting.Client_ID__c;
        String clientSecret = driveSetting.Client_Secret__c;

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://oauth2.googleapis.com/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');

        String body = 'client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode(clientSecret, 'UTF-8') +
                      '&refresh_token=' + EncodingUtil.urlEncode(conn.Refresh_Token__c, 'UTF-8') +
                      '&grant_type=refresh_token';
        req.setBody(body);

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() == 200) {
            Map<String, Object> responseData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            String newAccessToken = (String) responseData.get('access_token');
            conn.Token__c = newAccessToken;
            connectionsToUpdate.put(conn.Id, conn);
            return newAccessToken;
        } else {
            throw new CalloutException('Google Drive token refresh failed: Status=' + res.getStatusCode() + ' Body=' + res.getBody());
        }
    }

    public static void updateRefreshedConnections() {
        if (!connectionsToUpdate.isEmpty()) {
            update connectionsToUpdate.values();
            connectionsToUpdate.clear();
        }
    }

    public static void commitDeferredDml() {
        if (!recordsToUpdateMap.isEmpty()) {
            update recordsToUpdateMap.values();
            recordsToUpdateMap.clear();
        }
        if (!jiraIssuesToInsert.isEmpty()) {
            insert jiraIssuesToInsert;
            jiraIssuesToInsert.clear();
        }
        if (!logsToInsert.isEmpty()) {
            insert logsToInsert;
            logsToInsert.clear();
        }
        updateRefreshedConnections();
    }

    private static String getOrCreateDriveFolder(String folderName, String parentFolderId, String token) {
        if (token != null && token.startsWith('mock_')) {
            return 'mock_folder_id_' + Integer.valueOf(Math.random() * 100000);
        }

        // 1. Search for existing folder
        String query = 'name=\'' + folderName.replace('\'', '\\\'') + '\' and mimeType=\'application/vnd.google-apps.folder\' and trashed=false';
        if (String.isNotBlank(parentFolderId)) {
            query += ' and \'' + parentFolderId + '\' in parents';
        }
        
        HttpRequest searchReq = new HttpRequest();
        searchReq.setEndpoint('https://www.googleapis.com/drive/v3/files?q=' + EncodingUtil.urlEncode(query, 'UTF-8') + '&spaces=drive&fields=files(id,name)');
        searchReq.setMethod('GET');
        searchReq.setHeader('Authorization', 'Bearer ' + token);
        searchReq.setHeader('Accept', 'application/json');

        HttpResponse searchRes = new Http().send(searchReq);
        if (searchRes.getStatusCode() == 200) {
            Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(searchRes.getBody());
            List<Object> files = (List<Object>) respMap.get('files');
            if (files != null && !files.isEmpty()) {
                Map<String, Object> firstFile = (Map<String, Object>) files.get(0);
                return (String) firstFile.get('id');
            }
        } else {
            System.debug('SyncForce: Google Drive Folder Search failed: ' + searchRes.getBody());
        }

        // 2. Create if not found
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://www.googleapis.com/drive/v3/files');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        
        Map<String, Object> body = new Map<String, Object>{
            'name' => folderName,
            'mimeType' => 'application/vnd.google-apps.folder'
        };
        if (String.isNotBlank(parentFolderId)) {
            body.put('parents', new List<String>{ parentFolderId });
        }
        req.setBody(JSON.serialize(body));
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new CalloutException('Google Drive API Folder Create Error: Status=' + res.getStatusCode() + ' Body=' + res.getBody());
        }
        Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        return (String) respMap.get('id');
    }

    private static String resolveRecordFolderHierarchy(Workflow_Step__c step, Id recordId, String token) {
        // Build the structure: [Org Name] / [Object Label] / [Record Folder Name]
        String orgName = UserInfo.getOrganizationName();
        if (String.isBlank(orgName)) orgName = 'SyncForce_Uploads';

        String objectLabel = recordId.getSObjectType().getDescribe().getLabel();

        String folderName = '';
        if (step != null && String.isNotBlank(step.Payload_Template__c)) {
            try {
                Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(step.Payload_Template__c);
                String templateName = (String) config.get('message');
                folderName = parseTemplate(templateName, recordId);
            } catch (Exception e) {}
        }
        
        if (String.isBlank(folderName)) {
            // Default Record Folder naming
            String sObjName = recordId.getSObjectType().getDescribe().getName();
            String q = 'SELECT Id';
            Boolean hasNameField = Schema.getGlobalDescribe().get(sObjName).getDescribe().fields.getMap().containsKey('Name');
            if (hasNameField) {
                q += ', Name';
            }
            q += ' FROM ' + sObjName + ' WHERE Id = :recordId LIMIT 1';
            SObject record = Database.query(q);
            
            String recName = hasNameField ? (String) record.get('Name') : '';
            if (String.isBlank(recName)) {
                folderName = 'Record ' + recordId;
            } else {
                folderName = recName + ' - ' + recordId;
            }
        }

        // Resolve Org Folder
        String orgFolderId = getOrCreateDriveFolder(orgName, null, token);
        // Resolve Object Folder
        String objectFolderId = getOrCreateDriveFolder(objectLabel, orgFolderId, token);
        // Resolve Record Folder
        String recordFolderId = getOrCreateDriveFolder(folderName, objectFolderId, token);

        // Save folder ID to the parent record if possible
        String sObjName = recordId.getSObjectType().getDescribe().getName();
        SObject sObj = Schema.getGlobalDescribe().get(sObjName).newSObject(recordId);
        if (sObj.getSObjectType().getDescribe().fields.getMap().containsKey('Google_Drive_Folder_Id__c')) {
            sObj.put('Google_Drive_Folder_Id__c', recordFolderId);
            recordsToUpdateMap.put(recordId, sObj);
        }

        return recordFolderId;
    }

    private static void createGoogleDriveFolder(Workflow_Step__c step, Id recordId, String token) {
        String folderId = resolveRecordFolderHierarchy(step, recordId, token);
        System.debug('SyncForce: Ensured Google Drive folder hierarchy, Record Folder ID: ' + folderId);
    }

    private static void uploadFileToGoogleDrive(Workflow_Step__c step, Id recordId, Id fileId, String token) {
        String parentFolderId = null;
        if (step != null && String.isNotBlank(step.Payload_Template__c)) {
            try {
                Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(step.Payload_Template__c);
                if (config.containsKey('channel')) {
                    String selectedFolder = (String) config.get('channel');
                    if (String.isNotBlank(selectedFolder) && selectedFolder != 'root') {
                        parentFolderId = selectedFolder;
                    }
                }
            } catch (Exception e) {
                System.debug('Error parsing payload template for Google Drive upload: ' + e.getMessage());
            }
        }

        if (String.isBlank(parentFolderId)) {
            // Query the parent record's folder ID as fallback
            String sObjName = recordId.getSObjectType().getDescribe().getName();
            String q = 'SELECT Id';
            Boolean hasFolderField = Schema.getGlobalDescribe().get(sObjName).getDescribe().fields.getMap().containsKey('Google_Drive_Folder_Id__c');
            if (hasFolderField) {
                q += ', Google_Drive_Folder_Id__c';
            }
            q += ' FROM ' + sObjName + ' WHERE Id = :recordId LIMIT 1';
            SObject record = Database.query(q);
            parentFolderId = hasFolderField ? (String) record.get('Google_Drive_Folder_Id__c') : null;
            
            // If not found, resolve hierarchy dynamically
            if (String.isBlank(parentFolderId)) {
                parentFolderId = resolveRecordFolderHierarchy(step, recordId, token);
            }
        }

        List<ContentVersion> cvList = new List<ContentVersion>();
        if (fileId != null) {
            cvList = [SELECT Id, Title, PathOnClient, VersionData, FileType, ContentSize FROM ContentVersion WHERE Id = :fileId];
        } else {
            List<ContentDocumentLink> links = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :recordId];
            if (!links.isEmpty()) {
                Set<Id> docIds = new Set<Id>();
                for (ContentDocumentLink link : links) docIds.add(link.ContentDocumentId);
                cvList = [SELECT Id, Title, PathOnClient, VersionData, FileType, ContentSize FROM ContentVersion WHERE ContentDocumentId IN :docIds AND IsLatest = true];
            }
        }

        if (cvList.isEmpty()) {
            System.debug('SyncForce: No files found to upload for record ' + recordId);
            return;
        }

        for (ContentVersion cv : cvList) {
            if (token != null && token.startsWith('mock_')) {
                System.debug('SyncForce Mock: Uploaded file ' + cv.Title + ' to Google Drive Folder: ' + parentFolderId);
            } else {
                // Step 1: Create metadata-only record
                HttpRequest req1 = new HttpRequest();
                req1.setEndpoint('https://www.googleapis.com/drive/v3/files');
                req1.setMethod('POST');
                req1.setHeader('Authorization', 'Bearer ' + token);
                req1.setHeader('Content-Type', 'application/json');
                
                String fileExt = (String.isNotBlank(cv.PathOnClient) && cv.PathOnClient.contains('.')) ? cv.PathOnClient.substring(cv.PathOnClient.lastIndexOf('.')) : '';
                Map<String, Object> metadata = new Map<String, Object>{
                    'name' => cv.Title + fileExt,
                    'mimeType' => getMimeType(cv.FileType)
                };
                if (String.isNotBlank(parentFolderId)) {
                    metadata.put('parents', new List<String>{ parentFolderId });
                }
                req1.setBody(JSON.serialize(metadata));
                
                HttpResponse res1 = new Http().send(req1);
                if (res1.getStatusCode() != 200 && res1.getStatusCode() != 201) {
                    throw new CalloutException('Google Drive Upload Error (Step 1): Status=' + res1.getStatusCode() + ' Body=' + res1.getBody());
                }
                Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res1.getBody());
                String googleFileId = (String) respMap.get('id');
                
                // Step 2: Upload raw media data via PATCH
                HttpRequest req2 = new HttpRequest();
                req2.setEndpoint('https://www.googleapis.com/upload/drive/v3/files/' + googleFileId + '?uploadType=media');
                req2.setMethod('PATCH');
                req2.setHeader('Authorization', 'Bearer ' + token);
                req2.setHeader('Content-Type', getMimeType(cv.FileType));
                req2.setBodyAsBlob(cv.VersionData);
                
                HttpResponse res2 = new Http().send(req2);
                if (res2.getStatusCode() != 200) {
                    throw new CalloutException('Google Drive Upload Error (Step 2): Status=' + res2.getStatusCode() + ' Body=' + res2.getBody());
                }
                System.debug('SyncForce: Uploaded file ' + cv.Title + ' to Google Drive Folder: ' + parentFolderId + ' with File ID: ' + googleFileId);
            }
        }
    }

    private static String getMimeType(String fileType) {
        if (String.isBlank(fileType)) return 'application/octet-stream';
        String ft = fileType.toLowerCase();
        if (ft == 'pdf') return 'application/pdf';
        if (ft == 'jpg' || ft == 'jpeg') return 'image/jpeg';
        if (ft == 'png') return 'image/png';
        if (ft == 'txt') return 'text/plain';
        if (ft == 'csv') return 'text/csv';
        if (ft == 'zip') return 'application/zip';
        if (ft == 'xml') return 'application/xml';
        if (ft == 'json') return 'application/json';
        if (ft == 'html') return 'text/html';
        return 'application/octet-stream';
    }

    private static void createJiraIssue(Workflow_Step__c step, Id recordId, Id connectionId) {
        Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(step.Payload_Template__c);
        String projectKey = (String) config.get('channel');
        String messageTemplateStr = (String) config.get('message');
        
        String summaryTemplate = '';
        String descriptionTemplate = '';
        
        if (String.isNotBlank(messageTemplateStr)) {
            try {
                Map<String, Object> msgConfig = (Map<String, Object>) JSON.deserializeUntyped(messageTemplateStr);
                summaryTemplate = (String) msgConfig.get('summary');
                descriptionTemplate = (String) msgConfig.get('description');
            } catch (Exception e) {
                // If it is not JSON (e.g. plain text), use it as summary
                summaryTemplate = messageTemplateStr;
            }
        }
        
        String finalSummary = parseTemplate(summaryTemplate, recordId);
        String finalDescription = parseTemplate(descriptionTemplate, recordId);
        
        if (String.isBlank(finalSummary)) {
            finalSummary = 'New SyncForce Workflow Issue ' + recordId;
        }
        if (String.isBlank(finalDescription)) {
            finalDescription = 'No description provided';
        }
        
        JiraService.JiraCredentials creds = JiraService.getCredentials(connectionId);
        String authHeader = creds.authHeader;
        String baseUrl = creds.baseUrl;
        if (String.isBlank(projectKey)) {
            projectKey = creds.projectKey;
        }
        
        // Map Salesforce Priority to Jira Priority if it's a Case
        String jiraPriority = 'Medium';
        String objName = recordId.getSObjectType().getDescribe().getName();
        if (objName == 'Case') {
            Case c = [SELECT Priority FROM Case WHERE Id = :recordId LIMIT 1];
            Map<String, String> priorityMap = new Map<String, String>{
                'High'   => 'High',
                'Medium' => 'Medium',
                'Low'    => 'Low'
            };
            if (c.Priority != null && priorityMap.containsKey(c.Priority)) {
                jiraPriority = priorityMap.get(c.Priority);
            }
        }
        
        // Build JSON payload for Jira v3 issue
        Map<String, Object> payload = new Map<String, Object>{
            'fields' => new Map<String, Object>{
                'project'     => new Map<String, String>{ 'key' => projectKey },
                'summary'     => finalSummary,
                'description' => new Map<String, Object>{
                    'type'    => 'doc',
                    'version' => 1,
                    'content' => new List<Object>{
                        new Map<String, Object>{
                            'type'    => 'paragraph',
                            'content' => new List<Object>{
                                new Map<String, Object>{
                                    'type' => 'text',
                                    'text' => finalDescription
                                }
                            }
                        }
                    }
                },
                'issuetype' => new Map<String, String>{ 'name' => 'Task' },
                'priority'  => new Map<String, String>{ 'name' => jiraPriority }
            }
        };
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint(baseUrl.removeEnd('/') + '/rest/api/3/issue');
        req.setMethod('POST');
        req.setHeader('Authorization', authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setBody(JSON.serialize(payload));
        req.setTimeout(10000);
        
        HttpResponse res = new Http().send(req);
        
        if (res.getStatusCode() == 401 && connectionId != null) {
            try {
                System.debug('SyncForce: Jira access token expired. Refreshing token...');
                String newAccessToken = JiraService.refreshJiraToken(connectionId);
                req.setHeader('Authorization', 'Bearer ' + newAccessToken);
                res = new Http().send(req);
            } catch (Exception e) {
                System.debug('SyncForce: Jira token refresh or retry failed: ' + e.getMessage());
            }
        }
        
        if (res.getStatusCode() == 201) {
            Map<String, Object> responseBody = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            String jiraKey  = (String) responseBody.get('key');
            String jiraLink = baseUrl.removeEnd('/') + '/browse/' + jiraKey;
            
            // If it is a Case, write Jira details back to Case
            if (objName == 'Case') {
                recordsToUpdateMap.put(recordId, new Case(
                    Id                  = recordId,
                    SuppliedCompany   = jiraKey,
                    SuppliedName  = jiraLink
                ));
            }
            
            // Save mapping in separate database (Jira_Issue__c)
            jiraIssuesToInsert.add(new Jira_Issue__c(
                Jira_Issue_Key__c = jiraKey,
                Summary__c        = finalSummary.length() > 255 ? finalSummary.substring(0, 255) : finalSummary,
                Description__c    = finalDescription,
                Status__c         = 'To Do',
                Priority__c       = jiraPriority,
                Issue_Type__c     = 'Task',
                Project_Key__c    = projectKey,
                Jira_URL__c       = jiraLink,
                SF_Record_Id__c   = recordId,
                Connection_Id__c  = connectionId
            ));
            System.debug('✅ Jira issue created: ' + jiraKey);
        } else {
            throw new CalloutException('Jira API Error: Status=' + res.getStatusCode() + ' Body=' + res.getBody());
        }
    }
}