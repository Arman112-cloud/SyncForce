@RestResource(urlMapping='/ShopifyWebhook/*')
global class ShopifyWebhookListener {

    @HttpPost
    global static void handleWebhook() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;

        if (req == null || req.requestBody == null) {
            res.statusCode = 400;
            res.responseBody = Blob.valueOf('Empty request body');
            return;
        }

        String jsonStr = req.requestBody.toString();
        String topic = req.headers != null ? req.headers.get('X-Shopify-Topic') : null;
        if (String.isBlank(topic)) {
            topic = 'customers/create';
        }

        try {
            Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(jsonStr);
            Map<String, Object> customerMap = payload;
            if (payload.containsKey('customer')) {
                customerMap = (Map<String, Object>) payload.get('customer');
            }
            
            // Extract core fields
            String shopifyId = String.valueOf(customerMap.get('id'));
            String email = (String) customerMap.get('email');

            // Find Active Connection
            List<Connection__c> conns = [
                SELECT Id FROM Connection__c 
                WHERE Type__c = 'Shopify' AND Status__c = 'Active' 
                ORDER BY LastModifiedDate DESC LIMIT 1
            ];
            Id connectionId = !conns.isEmpty() ? conns[0].Id : null;

            // Find all active Shopify workflows
            List<Workflow__c> activeWorkflows = [
                SELECT Id, Object_Name__c, Config_JSON__c 
                FROM Workflow__c 
                WHERE Trigger_App__c = 'Shopify' AND Status__c = 'Active'
            ];

            if (activeWorkflows.isEmpty()) {
                res.statusCode = 200;
                res.responseBody = Blob.valueOf('No active Shopify workflows found.');
                return;
            }

            if (topic.endsWith('/delete') || topic.contains('delete')) {
                // Handle deletion
                List<Shopify_Mapping__c> mappings = [
                    SELECT Id, Salesforce_Record_Id__c 
                    FROM Shopify_Mapping__c 
                    WHERE Shopify_Record_Id__c = :shopifyId 
                    LIMIT 1
                ];

                if (!mappings.isEmpty()) {
                    Shopify_Mapping__c mapRec = mappings[0];
                    String sfRecordId = mapRec.Salesforce_Record_Id__c;
                    String sObjName = Id.valueOf(sfRecordId).getSObjectType().getDescribe().getName();
                    SObject toDelete = Schema.getGlobalDescribe().get(sObjName).newSObject(sfRecordId);
                    
                    SyncForceTriggerHandler.isTriggerDisabled = true;
                    delete toDelete;
                    SyncForceTriggerHandler.isTriggerDisabled = false;
                    
                    delete mapRec;

                    // Log success
                    Id wfId = activeWorkflows[0].Id;
                    logWebhookExecution(wfId, sfRecordId, 'Success', null);
                    
                    res.statusCode = 200;
                    res.responseBody = Blob.valueOf('Successfully deleted Salesforce record: ' + sfRecordId);
                    return;
                } else {
                    res.statusCode = 200;
                    res.responseBody = Blob.valueOf('Mapping not found for Shopify ID ' + shopifyId);
                    return;
                }
            }

            // Handle create or update
            for (Workflow__c wf : activeWorkflows) {
                List<Object> fieldMappings = (List<Object>) JSON.deserializeUntyped(wf.Config_JSON__c);
                if (fieldMappings == null || fieldMappings.isEmpty()) continue;

                String objectName = wf.Object_Name__c;
                SObject record = Schema.getGlobalDescribe().get(objectName).newSObject();

                // Find existing record mapping
                List<Shopify_Mapping__c> mappings = [
                    SELECT Id, Salesforce_Record_Id__c 
                    FROM Shopify_Mapping__c 
                    WHERE Shopify_Record_Id__c = :shopifyId 
                    LIMIT 1
                ];

                String existingRecordId = null;
                if (!mappings.isEmpty()) {
                    existingRecordId = mappings[0].Salesforce_Record_Id__c;
                    record.Id = existingRecordId;
                } else if (String.isNotBlank(email)) {
                    // Search by email field in mapped target
                    String emailField = 'Email';
                    for (Object m : fieldMappings) {
                        Map<String, Object> fm = (Map<String, Object>) m;
                        if (fm.get('shopifyField') == 'email') {
                            emailField = (String) fm.get('sfField');
                            break;
                        }
                    }
                    try {
                        String query = 'SELECT Id FROM ' + objectName + ' WHERE ' + emailField + ' = :email LIMIT 1';
                        List<SObject> existing = Database.query(query);
                        if (!existing.isEmpty()) {
                            existingRecordId = existing[0].Id;
                            record.Id = existingRecordId;
                        }
                    } catch (Exception ex) {
                        System.debug('Error looking up record by email: ' + ex.getMessage());
                    }
                }

                // Map fields dynamically
                for (Object m : fieldMappings) {
                    Map<String, Object> fm = (Map<String, Object>) m;
                    String sfField = (String) fm.get('sfField');
                    String shopifyField = (String) fm.get('shopifyField');
                    
                    if (String.isNotBlank(sfField) && String.isNotBlank(shopifyField)) {
                        Object val = getNestedValue(customerMap, shopifyField);
                        if (val != null) {
                            record.put(sfField, val);
                        }
                    }
                }

                // Validate required fields (e.g. LastName for Lead/Contact)
                if (objectName == 'Contact' || objectName == 'Lead') {
                    String lastNameVal = (String) record.get('LastName');
                    if (String.isBlank(lastNameVal)) {
                        throw new CalloutException('Required field "Last Name" is missing. Customer cannot be created/updated because Last Name is required.');
                    }
                }

                try {
                    SyncForceTriggerHandler.isTriggerDisabled = true;
                    upsert record;
                    SyncForceTriggerHandler.isTriggerDisabled = false;

                    // Save mapping record
                    SyncForceEngine.upsertShopifyMapping(connectionId, record.Id, shopifyId, objectName);
                    
                    // Log success
                    logWebhookExecution(wf.Id, record.Id, 'Success', null);
                } catch (DmlException e) {
                    SyncForceTriggerHandler.isTriggerDisabled = false;
                    String errorMsg = e.getDmlMessage(0);
                    logWebhookExecution(wf.Id, record.Id, 'Failed', errorMsg);
                    throw new CalloutException(errorMsg);
                } catch (Exception e) {
                    SyncForceTriggerHandler.isTriggerDisabled = false;
                    logWebhookExecution(wf.Id, record.Id, 'Failed', e.getMessage());
                    throw e;
                }
            }

            res.statusCode = 200;
            res.responseBody = Blob.valueOf('Success. Shopify webhook processed.');
        } catch (Exception e) {
            res.statusCode = 500;
            res.responseBody = Blob.valueOf('Webhook error: ' + e.getMessage() + '\n' + e.getStackTraceString());
            System.debug('Shopify Webhook Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
        }
    }

    private static Object getNestedValue(Map<String, Object> data, String path) {
        if (data == null || String.isBlank(path)) return null;
        if (!path.contains('.')) {
            return data.get(path);
        }
        
        List<String> parts = path.split('\\.');
        Map<String, Object> current = data;
        for (Integer i = 0; i < parts.size() - 1; i++) {
            Object obj = current.get(parts[i]);
            if (obj instanceof Map<String, Object>) {
                current = (Map<String, Object>) obj;
            } else {
                return null;
            }
        }
        return current.get(parts[parts.size() - 1]);
    }

    private static void logWebhookExecution(Id workflowId, Id recordId, String status, String errorMsg) {
        Execution_Log__c log = new Execution_Log__c(
            Workflow__c = workflowId,
            Target_Record_Id__c = recordId,
            Status__c = status
        );
        if (String.isNotBlank(errorMsg)) {
            log.Error_Message__c = errorMsg.left(255);
        }
        insert log;
    }
}
