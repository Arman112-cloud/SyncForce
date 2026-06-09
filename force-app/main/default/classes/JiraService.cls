public class JiraService {

    public class JiraCredentials {
        public String baseUrl;
        public String authHeader;
        public String projectKey;
    }

    public static JiraCredentials getCredentials() {
        return getCredentials(null);
    }

    public static JiraCredentials getCredentials(Id connectionId) {
        JiraCredentials creds = new JiraCredentials();
        creds.baseUrl = 'https://nsiqinfotech.atlassian.net';
        creds.projectKey = 'KAN';
        String email = 'narendra.champavat@nsiqinfotech.in';
        String apiToken = '';
        
        List<Connection__c> conns = new List<Connection__c>();
        if (connectionId != null) {
            conns = [
                SELECT Instance_URL__c, Account_Email__c, Token__c 
                FROM Connection__c 
                WHERE Id = :connectionId AND Status__c = 'Active' 
                LIMIT 1
            ];
        }
        if (conns.isEmpty()) {
            conns = [
                SELECT Instance_URL__c, Account_Email__c, Token__c 
                FROM Connection__c 
                WHERE Type__c = 'Jira' AND Status__c = 'Active' 
                ORDER BY CreatedDate DESC 
                LIMIT 1
            ];
        }
        if (!conns.isEmpty() && String.isNotBlank(conns[0].Token__c)) {
            creds.baseUrl = conns[0].Instance_URL__c;
            email = conns[0].Account_Email__c;
            apiToken = conns[0].Token__c;
        } else {
            List<Jira_Config__mdt> configs = [
                SELECT Jira_Base_URL__c, Email__c, API_Token__c, Project_Key__c
                FROM Jira_Config__mdt 
                LIMIT 1
            ];
            if (!configs.isEmpty()) {
                creds.baseUrl = configs[0].Jira_Base_URL__c;
                email = configs[0].Email__c;
                apiToken = configs[0].API_Token__c;
                creds.projectKey = configs[0].Project_Key__c;
            }
        }
        
        String rawCredentials = email + ':' + apiToken;
        String encodedCreds = EncodingUtil.base64Encode(Blob.valueOf(rawCredentials));
        creds.authHeader = 'Basic ' + encodedCreds;
        return creds;
    }

    @future(callout=true)
    public static void createJiraTask(String caseId) {
        JiraCredentials creds = getCredentials();
        String authHeader = creds.authHeader;

        // 3. Query the Case
        Case c = [
            SELECT Id, CaseNumber, Subject, Description, Priority
            FROM Case
            WHERE Id = :caseId
            LIMIT 1
        ];

        // 4. Map Salesforce Priority → Jira Priority
        Map<String, String> priorityMap = new Map<String, String>{
            'High'   => 'High',
            'Medium' => 'Medium',
            'Low'    => 'Low'
        };
        String jiraPriority = priorityMap.containsKey(c.Priority)
                              ? priorityMap.get(c.Priority)
                              : 'Medium';

        // 5. Build JSON payload for Jira
        //    Project Key  → KAN
        //    Base URL     → https://nsiqinfotech.atlassian.net
        Map<String, Object> payload = new Map<String, Object>{
            'fields' => new Map<String, Object>{
                'project'     => new Map<String, String>{ 'key' => 'KAN' },
                'summary'     => 'SF-' + c.CaseNumber + ': ' + c.Subject,
                'description' => new Map<String, Object>{
                    'type'    => 'doc',
                    'version' => 1,
                    'content' => new List<Object>{
                        new Map<String, Object>{
                            'type'    => 'paragraph',
                            'content' => new List<Object>{
                                new Map<String, Object>{
                                    'type' => 'text',
                                    'text' => String.isNotBlank(c.Description)
                                              ? c.Description
                                              : 'No description provided'
                                }
                            }
                        }
                    }
                },
                'issuetype' => new Map<String, String>{ 'name' => 'Task' },
                'priority'  => new Map<String, String>{ 'name' => jiraPriority }
            }
        };

        // 6. HTTP POST → https://nsiqinfotech.atlassian.net/rest/api/3/issue
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://nsiqinfotech.atlassian.net/rest/api/3/issue');
        req.setMethod('POST');
        req.setHeader('Authorization', authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');
        req.setBody(JSON.serialize(payload));
        req.setTimeout(10000);

        HttpResponse res = new Http().send(req);

        // 7. Handle response
        if (res.getStatusCode() == 201) {
            Map<String, Object> responseBody =
                (Map<String, Object>) JSON.deserializeUntyped(res.getBody());

            String jiraKey  = (String) responseBody.get('key');  // e.g. KAN-3
            String jiraId   = (String) responseBody.get('id');
            String jiraLink = 'https://nsiqinfotech.atlassian.net/browse/' + jiraKey;

            // Write Jira details back to the Case
            update new Case(
                Id                  = caseId,
                SuppliedCompany   = jiraKey,       // e.g. KAN-3
                SuppliedName  = jiraLink        // e.g. https://nsiqinfotech.atlassian.net/browse/KAN-3
            );

            System.debug('✅ Jira task created: ' + jiraKey);
            System.debug('🔗 Link: ' + jiraLink);

        } else {
            System.debug('❌ Jira API Error: ' + res.getStatusCode());
            System.debug('Response: ' + res.getBody());
        }
    }
}