public with sharing class SyncForceLeadTriggerHandler {
    
    public static void handleAfterInsert(List<Lead> newList) {
        if (SyncForceTriggerHandler.isTriggerDisabled) return;
        processWorkflows(newList, 'Record Creation', true);
    }
    
    public static void handleAfterUpdate(List<Lead> newList, Map<Id, Lead> oldMap) {
        if (SyncForceTriggerHandler.isTriggerDisabled) return;
        processWorkflows(newList, 'Record Update', false);
    }
    
    public static void handleAfterDelete(List<Lead> oldList) {
        if (SyncForceTriggerHandler.isTriggerDisabled) return;
        processWorkflows(oldList, 'Record Deletion', false);
    }
    
    private static void processWorkflows(List<Lead> leads, String triggerType, Boolean isInsert) {
        List<Workflow__c> activeWfs = [SELECT Id, Name, Trigger_Type__c FROM Workflow__c 
                                      WHERE Object_Name__c = 'Lead' AND Status__c = 'Active' 
                                      AND Trigger_Type__c = :triggerType];
        
        if (activeWfs.isEmpty()) return;
        
        for (Lead l : leads) {
            for (Workflow__c wf : activeWfs) {
                SyncForceEngine.executeWorkflow(wf.Id, l.Id);
            }
        }
    }
}