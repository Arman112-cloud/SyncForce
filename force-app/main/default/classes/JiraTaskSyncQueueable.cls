public with sharing class JiraTaskSyncQueueable implements Queueable, Database.AllowsCallouts {
    private String jqlQuery;
    
    public JiraTaskSyncQueueable(String jql) {
        this.jqlQuery = jql;
    }
    
    public void execute(QueueableContext qc) {
        JiraTaskSyncScheduler.syncIssuesFromJira(this.jqlQuery);
    }
}