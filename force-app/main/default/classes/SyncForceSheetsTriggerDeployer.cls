public with sharing class SyncForceSheetsTriggerDeployer {

    public static String getSessionId() {
        try {
            PageReference tempPage = Page.SyncForceSessionIdHelper;
            String content = Test.isRunningTest() ? 'SESSION_ID_STARTmock_session_idSESSION_ID_END' : tempPage.getContent().toString();
            Integer startIdx = content.indexOf('SESSION_ID_START') + 'SESSION_ID_START'.length();
            Integer endIdx = content.indexOf('SESSION_ID_END');
            if (startIdx >= 0 && endIdx > startIdx) {
                return content.substring(startIdx, endIdx).trim();
            }
        } catch (Exception e) {
            System.debug('Error getting session ID from VF: ' + e.getMessage());
        }
        return UserInfo.getSessionId();
    }

    @TestVisible
    private static Boolean mockTriggerDeployed = null;

    public static Boolean isTriggerDeployed(String objectName) {
        if (Test.isRunningTest() && mockTriggerDeployed != null) {
            return mockTriggerDeployed;
        }
        String cleanName = objectName.replaceAll('__c', '_c').replaceAll('[^a-zA-Z0-9_]', '');
        String triggerName = 'SyncForceSheets_' + cleanName + '_Trigger';
        List<ApexTrigger> triggers = [SELECT Id FROM ApexTrigger WHERE Name = :triggerName LIMIT 1];
        return !triggers.isEmpty();
    }

    @future(callout=true)
    public static void deployTriggerAsync(String objectName) {
        deployTrigger(objectName);
    }

    public static void deployTrigger(String objectName) {
        if (isTriggerDeployed(objectName)) {
            return;
        }

        String cleanName = objectName.replaceAll('__c', '_c').replaceAll('[^a-zA-Z0-9_]', '');
        String triggerName = 'SyncForceSheets_' + cleanName + '_Trigger';

        String triggerBody = 'trigger ' + triggerName + ' on ' + objectName + ' (after insert, after update, after delete) {\n' +
            '    if (Trigger.isAfter) {\n' +
            '        if (Trigger.isInsert) {\n' +
            '            SyncForceSheetsTriggerHandler.handleAfterInsert(Trigger.new);\n' +
            '        } else if (Trigger.isUpdate) {\n' +
            '            SyncForceSheetsTriggerHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);\n' +
            '        } else if (Trigger.isDelete) {\n' +
            '            SyncForceSheetsTriggerHandler.handleAfterDelete(Trigger.old);\n' +
            '        }\n' +
            '    }\n' +
            '}';

        // Prepare JSON request body
        Map<String, Object> reqBody = new Map<String, Object>{
            'Name' => triggerName,
            'TableEnumOrId' => objectName,
            'Body' => triggerBody,
            'ApiVersion' => 60.0
        };

        String endpoint = Url.getOrgDomainUrl().toExternalForm() + '/services/data/v60.0/tooling/sobjects/ApexTrigger';
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + getSessionId());
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(reqBody));

        Http http = new Http();
        if (!Test.isRunningTest()) {
            HttpResponse res = http.send(req);
            if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
                System.debug('Failed to deploy trigger: ' + res.getStatusCode() + ' ' + res.getBody());
                throw new CalloutException('Failed to dynamically deploy Apex trigger: ' + res.getBody());
            } else {
                System.debug('Successfully deployed trigger: ' + triggerName);
            }
        }
    }
}