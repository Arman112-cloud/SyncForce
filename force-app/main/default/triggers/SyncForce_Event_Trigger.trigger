trigger SyncForce_Event_Trigger on Event (after insert, after update, after delete) {
    if (GoogleCalendarController.isTriggerDisabled) {
        return;
    }
    
    if (Trigger.isAfter) {
        if (Trigger.isInsert) {
            GoogleCalendarSyncHandler.handleAfterInsert(Trigger.new);
        } else if (Trigger.isUpdate) {
            GoogleCalendarSyncHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
        } else if (Trigger.isDelete) {
            GoogleCalendarSyncHandler.handleAfterDelete(Trigger.old);
        }
    }
}
