trigger SyncForce_Task_Trigger on Task (after insert, after update, after delete) {
    if (JiraTaskSyncHandler.isTriggerDisabled) {
        return;
    }
    
    if (Trigger.isAfter) {
        if (Trigger.isInsert) {
            JiraTaskSyncHandler.handleAfterInsert(Trigger.new);
        } else if (Trigger.isUpdate) {
            JiraTaskSyncHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
        } else if (Trigger.isDelete) {
            JiraTaskSyncHandler.handleAfterDelete(Trigger.old);
        }
    }
}