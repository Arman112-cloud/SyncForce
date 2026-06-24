public with sharing class JiraService {

    // ─── Backward-compatible credentials type (used by SyncForceEngine + SyncForceController) ───
    public class JiraCredentials {
        public String authHeader { get; set; }
        public String baseUrl    { get; set; }
        public String projectKey { get; set; }

        public JiraCredentials(String authHeader, String baseUrl, String projectKey) {
            this.authHeader = authHeader;
            this.baseUrl    = baseUrl;
            this.projectKey = projectKey;
        }
    }

    /** Used by SyncForceController (no connection ID — picks the active Jira connection) */
    public static JiraCredentials getCredentials() {
        return getCredentials(null);
    }

    /** Used by SyncForceEngine (with a specific connection ID) */
    public static JiraCredentials getCredentials(Id connectionId) {
        List<Connection__c> conns;
        if (connectionId != null) {
            conns = [SELECT Id, Token__c, Instance_URL__c FROM Connection__c
                     WHERE Id = :connectionId LIMIT 1];
        } else {
            conns = [SELECT Id, Token__c, Instance_URL__c FROM Connection__c
                     WHERE Type__c = 'Jira' AND Status__c = 'Active'
                     ORDER BY LastModifiedDate DESC LIMIT 1];
        }

        if (conns.isEmpty()) {
            // Return mock credentials if no real connection exists
            return new JiraCredentials('Basic mock:mock', 'https://mock.atlassian.net', 'MOCK');
        }

        Connection__c conn = conns[0];
        String cloudId   = conn.Instance_URL__c;
        String authHeader = 'Bearer ' + conn.Token__c;
        // Build base URL so existing code appending /rest/api/3/... still works
        String baseUrl = String.isNotBlank(cloudId)
            ? 'https://api.atlassian.com/ex/jira/' + cloudId
            : 'https://mock.atlassian.net';

        return new JiraCredentials(authHeader, baseUrl, '');
    }


    private static Connection__c getJiraConnection() {
        List<Connection__c> conns = [
            SELECT Id, Token__c, Refresh_Token__c, Instance_URL__c, Account_Name__c, Account_Email__c
            FROM Connection__c
            WHERE Type__c = 'Jira' AND Status__c = 'Active'
            ORDER BY LastModifiedDate DESC
            LIMIT 1
        ];
        if (conns.isEmpty()) {
            throw new AuraHandledException('No active Jira connection found. Please connect Jira first.');
        }
        return conns[0];
    }

    private static String jiraEndpoint(String cloudId, String path) {
        return 'https://api.atlassian.com/ex/jira/' + cloudId + '/rest/api/3' + path;
    }

    private static HttpResponse callJira(String method, String endpoint, String body, Connection__c conn) {
        HttpResponse res = executeCallJira(method, endpoint, body, conn.Token__c);
        if (res.getStatusCode() == 401 && String.isNotBlank(conn.Refresh_Token__c) && !conn.Refresh_Token__c.startsWith('mock_')) {
            try {
                String newAccessToken = refreshJiraToken(conn.Id);
                res = executeCallJira(method, endpoint, body, newAccessToken);
            } catch (Exception e) {
                System.debug('Jira Refresh Token failed: ' + e.getMessage());
            }
        }
        return res;
    }

    private static HttpResponse executeCallJira(String method, String endpoint, String body, String accessToken) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod(method);
        req.setHeader('Authorization', 'Bearer ' + accessToken);
        req.setHeader('Accept', 'application/json');
        if (body != null) {
            req.setHeader('Content-Type', 'application/json');
            req.setBody(body);
        }
        req.setTimeout(20000);
        return new Http().send(req);
    }

    public static String refreshJiraToken(Id connectionId) {
        List<Connection__c> conns = [
            SELECT Id, Token__c, Refresh_Token__c, Instance_URL__c
            FROM Connection__c
            WHERE Id = :connectionId LIMIT 1
        ];
        if (conns.isEmpty()) {
            throw new CalloutException('Jira Connection record not found.');
        }
        Connection__c conn = conns[0];
        if (String.isBlank(conn.Refresh_Token__c) || conn.Refresh_Token__c.startsWith('mock_')) {
            return conn.Token__c;
        }

        SyncForce_App_Setting__mdt jiraSetting = SyncForce_App_Setting__mdt.getInstance('Jira');
        if (jiraSetting == null) {
            throw new CalloutException('Jira configuration is missing in Custom Metadata.');
        }

        String clientId     = jiraSetting.Client_ID__c;
        String clientSecret = jiraSetting.Client_Secret__c;

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://auth.atlassian.com/oauth/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(new Map<String, String>{
            'grant_type'    => 'refresh_token',
            'client_id'     => clientId,
            'client_secret' => clientSecret,
            'refresh_token' => conn.Refresh_Token__c
        }));

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() == 200) {
            Map<String, Object> tokenData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            String accessToken  = (String) tokenData.get('access_token');
            String refreshToken = (String) tokenData.get('refresh_token');

            conn.Token__c = accessToken;
            if (String.isNotBlank(refreshToken)) {
                conn.Refresh_Token__c = refreshToken;
            }
            update conn;
            return accessToken;
        } else {
            throw new CalloutException('Jira token refresh failed: ' + res.getStatusCode() + ' — ' + res.getBody());
        }
    }

    // Convert plain text to Atlassian Document Format (ADF) required by Jira API v3
    private static Map<String, Object> textToAdf(String text) {
        List<Object> contentNodes = new List<Object>();
        if (String.isNotBlank(text)) {
            for (String line : text.split('\n')) {
                contentNodes.add(new Map<String, Object>{
                    'type' => 'paragraph',
                    'content' => new List<Object>{
                        new Map<String, Object>{
                            'type' => 'text',
                            'text' => String.isBlank(line) ? ' ' : line
                        }
                    }
                });
            }
        }
        if (contentNodes.isEmpty()) {
            contentNodes.add(new Map<String, Object>{
                'type' => 'paragraph',
                'content' => new List<Object>{
                    new Map<String, Object>{'type' => 'text', 'text' => ' '}
                }
            });
        }
        return new Map<String, Object>{
            'type'    => 'doc',
            'version' => 1,
            'content' => contentNodes
        };
    }

    // ─── API Methods ─────────────────────────────────────────────────────────

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getJiraProjects() {
        Connection__c conn = getJiraConnection();
        String cloudId = conn.Instance_URL__c;
        if (String.isBlank(cloudId)) {
            throw new AuraHandledException('Jira site ID not found. Please reconnect Jira to refresh your credentials.');
        }

        HttpResponse res = callJira('GET', jiraEndpoint(cloudId, '/project'), null, conn);
        if (res.getStatusCode() != 200) {
            throw new AuraHandledException('Failed to fetch Jira projects: ' + res.getStatusCode());
        }

        List<Object> projects = (List<Object>) JSON.deserializeUntyped(res.getBody());
        List<Map<String, String>> result = new List<Map<String, String>>();
        for (Object p : projects) {
            Map<String, Object> proj = (Map<String, Object>) p;
            result.add(new Map<String, String>{
                'label' => (String) proj.get('name'),
                'value' => (String) proj.get('key')
            });
        }
        return result;
    }

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getJiraIssueTypes(String projectKey) {
        Connection__c conn = getJiraConnection();
        String cloudId = conn.Instance_URL__c;

        HttpResponse res = callJira('GET', jiraEndpoint(cloudId, '/issuetype'), null, conn);

        if (res.getStatusCode() != 200) {
            throw new AuraHandledException('Failed to fetch issue types: ' + res.getStatusCode());
        }

        List<Object> types = (List<Object>) JSON.deserializeUntyped(res.getBody());
        List<Map<String, String>> result = new List<Map<String, String>>();
        for (Object t : types) {
            Map<String, Object> typ = (Map<String, Object>) t;
            String name = (String) typ.get('name');
            if (name != null && !name.equalsIgnoreCase('Subtask') && !name.equalsIgnoreCase('Sub-task')) {
                result.add(new Map<String, String>{'label' => name, 'value' => name});
            }
        }
        return result;
    }

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getJiraPriorities() {
        Connection__c conn = getJiraConnection();
        String cloudId = conn.Instance_URL__c;

        HttpResponse res = callJira('GET', jiraEndpoint(cloudId, '/priority'), null, conn);
        if (res.getStatusCode() != 200) {
            return new List<Map<String, String>>{
                new Map<String, String>{'label' => 'Highest', 'value' => 'Highest'},
                new Map<String, String>{'label' => 'High',    'value' => 'High'},
                new Map<String, String>{'label' => 'Medium',  'value' => 'Medium'},
                new Map<String, String>{'label' => 'Low',     'value' => 'Low'},
                new Map<String, String>{'label' => 'Lowest',  'value' => 'Lowest'}
            };
        }

        List<Object> priorities = (List<Object>) JSON.deserializeUntyped(res.getBody());
        List<Map<String, String>> result = new List<Map<String, String>>();
        for (Object p : priorities) {
            Map<String, Object> pri = (Map<String, Object>) p;
            String name = (String) pri.get('name');
            if (name != null) {
                result.add(new Map<String, String>{'label' => name, 'value' => name});
            }
        }
        return result;
    }

    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getJiraAssignees(String projectKey) {
        Connection__c conn = getJiraConnection();
        String cloudId = conn.Instance_URL__c;
        String endpoint = jiraEndpoint(cloudId, '/user/assignable/search?project=' + projectKey + '&maxResults=50');

        HttpResponse res = callJira('GET', endpoint, null, conn);
        if (res.getStatusCode() != 200) {
            return new List<Map<String, String>>();
        }

        List<Object> users = (List<Object>) JSON.deserializeUntyped(res.getBody());
        List<Map<String, String>> result = new List<Map<String, String>>();
        for (Object u : users) {
            Map<String, Object> user = (Map<String, Object>) u;
            String accountId   = (String) user.get('accountId');
            String displayName = (String) user.get('displayName');
            if (accountId != null && displayName != null) {
                result.add(new Map<String, String>{'label' => displayName, 'value' => accountId});
            }
        }
        return result;
    }

    @AuraEnabled
    public static Map<String, String> createJiraIssue(
        String projectKey,
        String issueType,
        String summary,
        String description,
        String priority,
        String assigneeAccountId,
        String sfRecordId
    ) {
        Connection__c conn = getJiraConnection();
        String cloudId = conn.Instance_URL__c;
        if (String.isBlank(cloudId)) {
            throw new AuraHandledException('Jira site ID not found. Please reconnect Jira.');
        }

        // Build Jira issue payload
        Map<String, Object> fields = new Map<String, Object>{
            'project'   => new Map<String, String>{'key' => projectKey},
            'summary'   => summary,
            'issuetype' => new Map<String, String>{'name' => issueType}
        };
        if (String.isNotBlank(description)) {
            fields.put('description', textToAdf(description));
        }
        if (String.isNotBlank(priority)) {
            fields.put('priority', new Map<String, String>{'name' => priority});
        }
        if (String.isNotBlank(assigneeAccountId)) {
            fields.put('assignee', new Map<String, String>{'accountId' => assigneeAccountId});
        }

        String body = JSON.serialize(new Map<String, Object>{'fields' => fields});
        HttpResponse res = callJira('POST', jiraEndpoint(cloudId, '/issue'), body, conn);

        if (res.getStatusCode() != 201) {
            throw new AuraHandledException('Failed to create Jira issue: ' + res.getStatusCode() + ' — ' + res.getBody());
        }

        Map<String, Object> created = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        String issueKey = (String) created.get('key');
        String jiraUrl  = 'https://your-domain.atlassian.net/browse/' + issueKey;

        // Try to get the real site URL from a lookup
        List<Connection__c> connLookup = [SELECT Instance_URL__c FROM Connection__c
                                          WHERE Type__c = 'Jira' AND Status__c = 'Active' LIMIT 1];
        if (!connLookup.isEmpty() && String.isNotBlank(connLookup[0].Instance_URL__c)) {
            // The Instance_URL__c stores cloudId — use the Atlassian URL pattern
            jiraUrl = 'https://your-domain.atlassian.net/browse/' + issueKey;
        }

        // Create a mirrored Jira_Issue__c record in Salesforce (bi-directional sync)
        Jira_Issue__c sfIssue = new Jira_Issue__c(
            Jira_Issue_Key__c = issueKey,
            Summary__c        = summary.length() > 255 ? summary.substring(0, 255) : summary,
            Description__c    = description,
            Status__c         = 'To Do',
            Priority__c       = priority,
            Issue_Type__c     = issueType,
            Project_Key__c    = projectKey,
            Jira_URL__c       = jiraUrl,
            SF_Record_Id__c   = sfRecordId,
            Connection_Id__c  = conn.Id
        );
        insert sfIssue;

        return new Map<String, String>{
            'issueKey' => issueKey,
            'jiraUrl'  => jiraUrl,
            'sfId'     => sfIssue.Id
        };
    }

    @AuraEnabled(cacheable=false)
    public static List<Jira_Issue__c> getSyncedIssues() {
        return [
            SELECT Id, Name, Jira_Issue_Key__c, Summary__c, Status__c,
                   Priority__c, Issue_Type__c, Assignee__c, Project_Key__c,
                   Jira_URL__c, SF_Record_Id__c, CreatedDate
            FROM Jira_Issue__c
            ORDER BY CreatedDate DESC
            LIMIT 100
        ];
    }
}