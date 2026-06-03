trigger ContentDocumentLinkTrigger on ContentDocumentLink (after insert) {
    if (Trigger.isAfter && Trigger.isInsert) {
        SyncForceTriggerHandler.handleAfterInsertLink(Trigger.new);
    }
}