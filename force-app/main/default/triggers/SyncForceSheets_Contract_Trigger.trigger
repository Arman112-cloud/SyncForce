trigger SyncForceSheets_Contract_Trigger on Contract (after insert, after update, after delete) {
    if (Trigger.isAfter) {
        if (Trigger.isInsert) {
            SyncForceSheetsTriggerHandler.handleAfterInsert(Trigger.new);
        } else if (Trigger.isUpdate) {
            SyncForceSheetsTriggerHandler.handleAfterUpdate(Trigger.new, Trigger.oldMap);
        } else if (Trigger.isDelete) {
            SyncForceSheetsTriggerHandler.handleAfterDelete(Trigger.old);
        }
    }
}