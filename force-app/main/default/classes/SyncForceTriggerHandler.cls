public with sharing class SyncForceTriggerHandler {
    
    public static Boolean isTriggerDisabled = false;
    
    // De-duplication guard to prevent running the same workflow for the same record and event in a single transaction
    private static Set<String> processedKeys = new Set<String>();
    
    public static void handleAfterInsert(List<SObject> newList) {
        if (isTriggerDisabled) return;
        if (newList == null || newList.isEmpty()) return;
        String objectName = newList[0].getSObjectType().getDescribe().getName();
        processWorkflows(newList, objectName, 'Record Creation');
    }
    
    public static void handleAfterUpdate(List<SObject> newList, Map<Id, SObject> oldMap) {
        if (isTriggerDisabled) return;
        if (newList == null || newList.isEmpty()) return;
        String objectName = newList[0].getSObjectType().getDescribe().getName();
        processWorkflows(newList, objectName, 'Record Update');
    }
    
    public static void handleAfterDelete(List<SObject> oldList) {
        if (isTriggerDisabled) return;
        if (oldList == null || oldList.isEmpty()) return;
        String objectName = oldList[0].getSObjectType().getDescribe().getName();
        processWorkflows(oldList, objectName, 'Record Deletion');
    }

    public static void handleAfterInsertLink(List<ContentDocumentLink> newLinks) {
        if (newLinks == null || newLinks.isEmpty()) return;
        
        Map<String, List<ContentDocumentLink>> linksByObj = new Map<String, List<ContentDocumentLink>>();
        Set<Id> docIds = new Set<Id>();
        
        for (ContentDocumentLink link : newLinks) {
            if (link.LinkedEntityId == null) continue;
            String objectName = link.LinkedEntityId.getSObjectType().getDescribe().getName();
            
            if (!linksByObj.containsKey(objectName)) {
                linksByObj.put(objectName, new List<ContentDocumentLink>());
            }
            linksByObj.get(objectName).add(link);
            docIds.add(link.ContentDocumentId);
        }
        
        if (linksByObj.isEmpty()) return;
        
        Map<Id, Id> docToVersionMap = new Map<Id, Id>();
        for (ContentVersion cv : [SELECT Id, ContentDocumentId FROM ContentVersion WHERE ContentDocumentId IN :docIds AND IsLatest = true]) {
            docToVersionMap.put(cv.ContentDocumentId, cv.Id);
        }
        
        List<Workflow__c> activeWfs = [SELECT Id, Object_Name__c FROM Workflow__c 
                                       WHERE Object_Name__c IN :linksByObj.keySet() AND Status__c = 'Active' 
                                       AND Trigger_Type__c IN ('File Upload', 'New or Updated File on Record')];
                                       
        if (activeWfs.isEmpty()) return;
        
        Map<String, List<Workflow__c>> wfsByObj = new Map<String, List<Workflow__c>>();
        for (Workflow__c wf : activeWfs) {
            if (!wfsByObj.containsKey(wf.Object_Name__c)) {
                wfsByObj.put(wf.Object_Name__c, new List<Workflow__c>());
            }
            wfsByObj.get(wf.Object_Name__c).add(wf);
        }
        
        for (String objName : linksByObj.keySet()) {
            if (!wfsByObj.containsKey(objName)) continue;
            
            for (ContentDocumentLink link : linksByObj.get(objName)) {
                Id versionId = docToVersionMap.get(link.ContentDocumentId);
                if (versionId == null) continue;
                
                for (Workflow__c wf : wfsByObj.get(objName)) {
                    String key = wf.Id + '-' + link.LinkedEntityId + '-' + versionId + '-FileUpload';
                    if (!processedKeys.contains(key)) {
                        processedKeys.add(key);
                        SyncForceEngine.executeWorkflow(wf.Id, link.LinkedEntityId, versionId);
                    }
                }
            }
        }
    }
    
    private static void processWorkflows(List<SObject> records, String objectName, String triggerType) {
        List<Workflow__c> activeWfs = [SELECT Id, Name, Trigger_Type__c FROM Workflow__c 
                                       WHERE Object_Name__c = :objectName AND Status__c = 'Active' 
                                       AND Trigger_Type__c = :triggerType];
        
        if (activeWfs.isEmpty()) return;
        
        for (SObject r : records) {
            for (Workflow__c wf : activeWfs) {
                String key = wf.Id + '-' + r.Id + '-' + triggerType;
                if (!processedKeys.contains(key)) {
                    processedKeys.add(key);
                    SyncForceEngine.executeWorkflow(wf.Id, r.Id, null);
                }
            }
        }
    }
}