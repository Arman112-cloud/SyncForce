public with sharing class SyncForceSheetsTriggerHandler {
    private static Set<String> processedKeys = new Set<String>();
    public static Boolean bypassTrigger = false;

    public static void handleAfterInsert(List<SObject> newList) {
        if (bypassTrigger) return;
        if (newList == null || newList.isEmpty()) return;
        String objectName = newList[0].getSObjectType().getDescribe().getName();
        processSyncs(newList, objectName, 'Record Creation');
    }

    public static void handleAfterUpdate(List<SObject> newList, Map<Id, SObject> oldMap) {
        if (bypassTrigger) return;
        if (newList == null || newList.isEmpty()) return;
        String objectName = newList[0].getSObjectType().getDescribe().getName();
        processSyncs(newList, objectName, 'Record Update');
    }

    public static void handleAfterDelete(List<SObject> oldList) {
        if (bypassTrigger) return;
        if (oldList == null || oldList.isEmpty()) return;
        String objectName = oldList[0].getSObjectType().getDescribe().getName();
        processSyncs(oldList, objectName, 'Record Deletion');
    }

    private static void processSyncs(List<SObject> records, String objectName, String triggerType) {
        List<Google_Sheets_Sync__c> activeSyncs = [SELECT Id, Sync_Direction__c FROM Google_Sheets_Sync__c 
                                                   WHERE Salesforce_Object__c = :objectName AND Status__c = 'Active'];
        
        if (activeSyncs.isEmpty()) return;

        for (SObject r : records) {
            for (Google_Sheets_Sync__c sync : activeSyncs) {
                // Ignore outbound sync if sync direction is sheet -> salesforce only
                if (sync.Sync_Direction__c == 'Sheet -> Salesforce') {
                    continue;
                }
                
                String key = sync.Id + '-' + r.Id + '-' + triggerType;
                if (!processedKeys.contains(key)) {
                    processedKeys.add(key);
                    // Deletion, insertion, or update
                    String opType = 'Record Update';
                    if (triggerType == 'Record Creation') {
                        opType = 'Record Creation';
                    } else if (triggerType == 'Record Deletion') {
                        opType = 'Record Deletion';
                    }
                    SyncForceGoogleSheetsEngine.syncRecordAsync(sync.Id, r.Id, opType);
                }
            }
        }
    }
}