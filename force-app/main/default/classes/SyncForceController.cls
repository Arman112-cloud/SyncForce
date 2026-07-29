public with sharing class SyncForceController {
    
    @AuraEnabled(cacheable=false)
    public static List<Connection__c> getConnections() {
        return [SELECT Id, Name, Type__c, Status__c, Auth_Type__c, Account_Name__c, Account_Email__c,
                       (SELECT Id FROM Workflows__r WHERE Status__c = 'Active') 
                FROM Connection__c ORDER BY CreatedDate DESC];
    }
    
    @AuraEnabled(cacheable=false)
    public static List<Workflow__c> getWorkflows() {
        return [SELECT Id, Name, Object_Name__c, Trigger_Type__c, Status__c, Description__c,
                       Connection__c, Connection__r.Type__c,
                       (SELECT Id, Action_Type__c FROM Workflow_Steps__r ORDER BY Order__c ASC)
                FROM Workflow__c ORDER BY CreatedDate DESC];
    }
    
    @AuraEnabled(cacheable=false)
    public static List<Execution_Log__c> getExecutionLogs() {
        return [SELECT Id, Name, Workflow__r.Name, Workflow__r.Object_Name__c, Workflow__r.Trigger_Type__c, Status__c, Execution_Time__c, Target_Record_Id__c, Error_Message__c, CreatedDate FROM Execution_Log__c ORDER BY CreatedDate DESC LIMIT 50];
    }

    @AuraEnabled
    public static void toggleWorkflowStatus(Id workflowId) {
        Workflow__c wf = [SELECT Id, Status__c FROM Workflow__c WHERE Id = :workflowId LIMIT 1];
        wf.Status__c = (wf.Status__c == 'Active' ? 'Inactive' : 'Active');
        update wf;
    }

    @AuraEnabled
    public static void deleteWorkflow(Id workflowId) {
        delete [SELECT Id FROM Workflow__c WHERE Id = :workflowId];
    }

    @AuraEnabled
    public static void deleteConnection(Id connectionId) {
        try {
            Connection__c conn = [SELECT Type__c FROM Connection__c WHERE Id = :connectionId LIMIT 1];
            if (conn.Type__c == 'Shopify') {
                delete [SELECT Id FROM Workflow__c WHERE Trigger_App__c = 'Shopify'];
                delete [SELECT Id FROM Shopify_Mapping__c WHERE Connection__c = :connectionId];
                delete [SELECT Id FROM Connection__c WHERE Type__c = 'Shopify'];
            } else {
                delete [SELECT Id FROM Workflow__c WHERE Connection__c = :connectionId];
                delete conn;
            }
        } catch (Exception e) {
            throw new AuraHandledException('Failed to remove connection: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Connection__c createMockConnection(String type, String name, String email) {
        try {
            Connection__c conn = new Connection__c();
            conn.Name = type + ' - ' + name;
            conn.Type__c = type;
            conn.Token__c = 'mock_token_' + type.toLowerCase();
            conn.Status__c = 'Active';
            conn.Auth_Type__c = 'Token';
            conn.Account_Name__c = name;
            conn.Account_Email__c = email;
            if (type == 'Jira') {
                conn.Instance_URL__c = 'https://nsiqinfotech.atlassian.net';
            } else if (type == 'Shopify') {
                conn.Instance_URL__c = 'https://nsiqinfotech.atlassian.net';
            }
            insert conn;
            return conn;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to create connection: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Connection__c saveJiraConnection(String name, String email, String apiToken, String baseUrl) {
        try {
            String cleanedUrl = String.isNotBlank(baseUrl) ? baseUrl.trim().removeEnd('/') : '';
            
            // Attempt simple validation for real Atlassian URLs
            if (String.isNotBlank(apiToken) && !apiToken.startsWith('mock') && String.isNotBlank(cleanedUrl) && cleanedUrl.contains('.atlassian.net')) {
                try {
                    String rawCredentials = email + ':' + apiToken;
                    String encodedCreds = EncodingUtil.base64Encode(Blob.valueOf(rawCredentials));
                    
                    HttpRequest req = new HttpRequest();
                    req.setEndpoint(cleanedUrl + '/rest/api/3/myself');
                    req.setMethod('GET');
                    req.setHeader('Authorization', 'Basic ' + encodedCreds);
                    req.setHeader('Accept', 'application/json');
                    req.setTimeout(5000);
                    
                    HttpResponse res = new Http().send(req);
                    if (res.getStatusCode() == 401 || res.getStatusCode() == 403) {
                        throw new CalloutException('Unauthorized. Please check Atlassian Email and API Token.');
                    } else if (res.getStatusCode() == 404) {
                        throw new CalloutException('Jira Base URL not found.');
                    } else if (res.getStatusCode() != 200) {
                        System.debug('Jira Validation returned status: ' + res.getStatusCode());
                    }
                } catch (Exception ce) {
                    System.debug('Jira validation check failed: ' + ce.getMessage());
                    if (ce.getMessage().contains('Unauthorized') || ce.getMessage().contains('not found')) {
                        throw new AuraHandledException('Connection Validation Failed: ' + ce.getMessage());
                    }
                }
            }

            List<Connection__c> existing = [SELECT Id FROM Connection__c WHERE Type__c = 'Jira' AND Account_Email__c = :email LIMIT 1];
            Connection__c conn = existing.isEmpty() ? new Connection__c() : existing[0];
            
            conn.Name = 'Jira - ' + name;
            conn.Type__c = 'Jira';
            conn.Token__c = apiToken;
            conn.Instance_URL__c = cleanedUrl;
            conn.Status__c = 'Active';
            conn.Auth_Type__c = 'Token';
            conn.Account_Name__c = name;
            conn.Account_Email__c = email;
            
            upsert conn;
            return conn;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to save Jira connection: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static List<Map<String, String>> getJiraProjects() {
        List<Map<String, String>> options = new List<Map<String, String>>();
        try {
            JiraService.JiraCredentials creds = JiraService.getCredentials();
            
            if (creds.authHeader.contains(':') || creds.baseUrl.contains('mock') || creds.authHeader.contains('mock')) {
                // Return fallback mock projects
                options.add(new Map<String, String>{ 'label' => 'Sales Operations (SALES)', 'value' => 'SALES' });
                options.add(new Map<String, String>{ 'label' => 'Customer Support (SUPPORT)', 'value' => 'SUPPORT' });
                options.add(new Map<String, String>{ 'label' => 'Engineering Bug Tracker (BUG)', 'value' => 'BUG' });
                return options;
            }

            HttpRequest req = new HttpRequest();
            req.setEndpoint(creds.baseUrl + '/rest/api/3/project');
            req.setMethod('GET');
            req.setHeader('Authorization', creds.authHeader);
            req.setHeader('Accept', 'application/json');
            req.setTimeout(8000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            if (res.getStatusCode() == 200) {
                List<Object> projects = (List<Object>) JSON.deserializeUntyped(res.getBody());
                for (Object projObj : projects) {
                    Map<String, Object> proj = (Map<String, Object>) projObj;
                    options.add(new Map<String, String>{
                        'label' => (String) proj.get('name') + ' (' + (String) proj.get('key') + ')',
                        'value' => (String) proj.get('key')
                    });
                }
            } else {
                System.debug('Jira projects query failed: ' + res.getStatusCode());
                options.add(new Map<String, String>{ 'label' => 'Sales Operations (SALES)', 'value' => 'SALES' });
                options.add(new Map<String, String>{ 'label' => 'Customer Support (SUPPORT)', 'value' => 'SUPPORT' });
                options.add(new Map<String, String>{ 'label' => 'Engineering Bug Tracker (BUG)', 'value' => 'BUG' });
            }
        } catch (Exception e) {
            System.debug('Error getting Jira projects: ' + e.getMessage());
            options.add(new Map<String, String>{ 'label' => 'Sales Operations (SALES)', 'value' => 'SALES' });
            options.add(new Map<String, String>{ 'label' => 'Customer Support (SUPPORT)', 'value' => 'SUPPORT' });
            options.add(new Map<String, String>{ 'label' => 'Engineering Bug Tracker (BUG)', 'value' => 'BUG' });
        }
        return options;
    }

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getWorkflowDetails(Id workflowId) {
        Workflow__c wf = [SELECT Id, Name, Object_Name__c, Trigger_Type__c, Status__c, Condition_Logic__c, Trigger_App__c, Connection__r.Type__c,
                         (SELECT Action_Type__c, Payload_Template__c FROM Workflow_Steps__r ORDER BY Order__c ASC LIMIT 1)
                         FROM Workflow__c WHERE Id = :workflowId LIMIT 1];
        
        Map<String, Object> details = new Map<String, Object>{
            'id' => wf.Id,
            'name' => wf.Name,
            'object' => wf.Object_Name__c,
            'event' => wf.Trigger_Type__c,
            'status' => wf.Status__c,
            'condition' => wf.Condition_Logic__c != null ? JSON.deserializeUntyped(wf.Condition_Logic__c) : null,
            'Trigger_App__c' => wf.Trigger_App__c,
            'Connection_Type__c' => wf.Connection__r != null ? wf.Connection__r.Type__c : null
        };
        
        if (!wf.Workflow_Steps__r.isEmpty()) {
            Workflow_Step__c step = wf.Workflow_Steps__r[0];
            details.put('action', step.Action_Type__c);
            Map<String, Object> config = (Map<String, Object>)JSON.deserializeUntyped(step.Payload_Template__c);
            details.put('channel', config.get('channel'));
            details.put('message', config.get('message'));
        }
        return details;
    }

    @AuraEnabled
    public static String getSlackAuthUrl(String connectionId) {
        SyncForce_App_Setting__mdt slackSetting = SyncForce_App_Setting__mdt.getInstance('Slack');
        if (slackSetting == null) {
            throw new AuraHandledException('Slack authentication configuration is missing in Custom Metadata.');
        }
        
        String clientId = slackSetting.Client_ID__c;
        String scope = slackSetting.Scopes__c;
        String authUrl = slackSetting.Auth_URL__c;
        String redirectPath = slackSetting.Redirect_URI_Path__c != null ? slackSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;
        
        String state = 'Slack';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }
        
        return authUrl +
               '?client_id=' + clientId +
               '&scope=' + scope +
               '&user_scope=chat:write' +
               '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
               '&state=' + state;
    }

    @AuraEnabled
    public static String getGoogleDriveAuthUrl(String connectionId) {
        SyncForce_App_Setting__mdt driveSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        if (driveSetting == null) {
            throw new AuraHandledException('Google Drive authentication configuration is missing in Custom Metadata.');
        }
        
        String clientId = driveSetting.Client_ID__c;
        String scope = driveSetting.Scopes__c;
        String authUrl = driveSetting.Auth_URL__c;
        String redirectPath = driveSetting.Redirect_URI_Path__c != null ? driveSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;
        
        String state = 'GoogleDrive';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }
        
        return authUrl +
               '?client_id=' + clientId +
               '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8') +
               '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
               '&access_type=offline' +
               '&prompt=select_account%20consent' +
               '&response_type=code' +
               '&state=' + state;
    }

    @AuraEnabled
    public static String getGoogleCalendarAuthUrl(String connectionId) {
        SyncForce_App_Setting__mdt calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleCalendar');
        if (calSetting == null) {
            // Fallback to GoogleDrive settings if GoogleCalendar not yet deployed
            calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        }
        if (calSetting == null) {
            throw new AuraHandledException('Google Calendar authentication configuration is missing in Custom Metadata.');
        }
        
        String clientId = calSetting.Client_ID__c;
        String scope = calSetting.Scopes__c != null ? calSetting.Scopes__c : 'https://www.googleapis.com/auth/calendar';
        String authUrl = calSetting.Auth_URL__c != null ? calSetting.Auth_URL__c : 'https://accounts.google.com/o/oauth2/v2/auth';
        String redirectPath = calSetting.Redirect_URI_Path__c != null ? calSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;
        
        String state = 'GoogleCalendar';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }
        
        return authUrl +
               '?client_id=' + clientId +
               '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8') +
               '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
               '&access_type=offline' +
               '&prompt=select_account%20consent' +
               '&response_type=code' +
               '&state=' + state;
    }

    @AuraEnabled
    public static String getJiraAuthUrl(String connectionId) {
        SyncForce_App_Setting__mdt jiraSetting = SyncForce_App_Setting__mdt.getInstance('Jira');
        if (jiraSetting == null) {
            throw new AuraHandledException('Jira authentication configuration is missing in Custom Metadata.');
        }

        String clientId     = jiraSetting.Client_ID__c;
        String scope        = jiraSetting.Scopes__c;
        String redirectPath = jiraSetting.Redirect_URI_Path__c != null
                                ? jiraSetting.Redirect_URI_Path__c
                                : '/apex/SyncForceCallback';
        String vfPageUrl    = Url.getOrgDomainUrl().toExternalForm() + redirectPath;

        String state = 'Jira';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }

        return 'https://auth.atlassian.com/authorize'
            + '?audience=api.atlassian.com'
            + '&client_id=' + clientId
            + '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8').replace('+', '%20')
            + '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8')
            + '&state=' + state
            + '&response_type=code'
            + '&prompt=login';
    }


    @AuraEnabled
    public static String getShopifyAuthUrl(String connectionId, String storeUrl) {
        SyncForce_App_Setting__mdt shopifySetting = SyncForce_App_Setting__mdt.getInstance('Shopify');
        if (shopifySetting == null) {
            throw new AuraHandledException('Shopify authentication configuration is missing in Custom Metadata.');
        }

        String clientId     = shopifySetting.Client_ID__c;
        String scope        = shopifySetting.Scopes__c;
        String authUrl      = shopifySetting.Auth_URL__c;
        String redirectPath = shopifySetting.Redirect_URI_Path__c != null ? shopifySetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        String orgDomain    = Url.getOrgDomainUrl().toExternalForm();
        String vfPageUrl;
        if (orgDomain.contains('.develop.my.salesforce.com')) {
            vfPageUrl = orgDomain.replace('.develop.my.salesforce.com', '--c.develop.vf.force.com') + redirectPath;
        } else if (orgDomain.contains('.sandbox.my.salesforce.com')) {
            vfPageUrl = orgDomain.replace('.sandbox.my.salesforce.com', '--c.sandbox.vf.force.com') + redirectPath;
        } else if (orgDomain.contains('.my.salesforce.com')) {
            vfPageUrl = orgDomain.replace('.my.salesforce.com', '--c.vf.force.com') + redirectPath;
        } else {
            vfPageUrl = orgDomain + redirectPath;
        }

        String state = 'Shopify';
        if (String.isNotBlank(connectionId)) {
            state += '_' + connectionId;
        }

        // MOCK MODE FOR TESTING: If client ID is YOUR_SHOPIFY_CLIENT_ID, mock the OAuth callback directly
        if (clientId == 'YOUR_SHOPIFY_CLIENT_ID') {
            return vfPageUrl + '?code=mock_oauth_code&state=' + state + '&shop=' + storeUrl;
        }

        if (String.isNotBlank(storeUrl)) {
            authUrl = authUrl.replace('{shop}', storeUrl.replace('.myshopify.com', ''));
        } else {
            authUrl = authUrl.replace('{shop}', 'default-shop');
        }

        return authUrl
            + '?client_id=' + clientId
            + '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8')
            + '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8')
            + '&state=' + state;
    }

    @AuraEnabled(cacheable=true)
    public static String getSlackScopes() {
        SyncForce_App_Setting__mdt slackSetting = SyncForce_App_Setting__mdt.getInstance('Slack');
        return slackSetting != null ? slackSetting.Scopes__c : '';
    }

    @AuraEnabled(cacheable=true)
    public static String getAppScopes(String appName) {
        String devName = appName;
        if (appName == 'Google Drive') {
            devName = 'GoogleDrive';
        }
        SyncForce_App_Setting__mdt setting = SyncForce_App_Setting__mdt.getInstance(devName);
        return setting != null ? setting.Scopes__c : '';
    }

    @AuraEnabled
    public static void activateWorkflow(Id workflowId, String name, String obj, String event, String action, String channel, String msgTemplate, String conditionJson) {
        try {
            String connType = 'Slack';
            if (String.isNotBlank(action)) {
                if (action.startsWith('Google Drive')) {
                    connType = 'Google Drive';
                } else if (action.startsWith('Gmail')) {
                    connType = 'Gmail';
                } else if (action.startsWith('QB')) {
                    connType = 'QuickBooks';
                } else if (action.startsWith('HubSpot')) {
                    connType = 'HubSpot';
                } else if (action.startsWith('Jira')) {
                    connType = 'Jira';
                }
            }

            Connection__c activeConn = [SELECT Id FROM Connection__c WHERE Type__c = :connType AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
            
            Workflow__c wf;
            if (workflowId != null) {
                wf = [SELECT Id FROM Workflow__c WHERE Id = :workflowId LIMIT 1];
            } else {
                wf = new Workflow__c();
                wf.Status__c = 'Active';
                wf.Connection__c = activeConn.Id;
            }

            
            wf.Name = String.isNotBlank(name) ? name : 'Notify Slack on ' + obj + ' ' + event;
            wf.Object_Name__c = obj;
            wf.Trigger_Type__c = event;
            wf.Condition_Logic__c = conditionJson;
            upsert wf;

            Workflow_Step__c step;
            if (workflowId != null) {
                step = [SELECT Id FROM Workflow_Step__c WHERE Workflow__c = :wf.Id ORDER BY Order__c ASC LIMIT 1];
            } else {
                step = new Workflow_Step__c();
                step.Workflow__c = wf.Id;
                step.Order__c = 1;
            }
            
            step.Action_Type__c = action;
            Map<String, String> config = new Map<String, String>{
                'channel' => channel,
                'message' => msgTemplate
            };
            step.Payload_Template__c = JSON.serialize(config);
            upsert step;

            // Dynamically deploy generic Apex trigger on the SObject if it doesn't already exist
            if (String.isNotBlank(obj) && !SyncForceTriggerDeployer.isTriggerDeployed(obj)) {
                SyncForceTriggerDeployer.deployTriggerAsync(obj);
            }
        } catch (Exception e) {
            throw new AuraHandledException('Activation Error: ' + e.getMessage());
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getObjectFields(String objectName) {
        List<Map<String, Object>> options = new List<Map<String, Object>>();
        try {
            Map<String, SObjectField> fieldMap = Schema.getGlobalDescribe().get(objectName).getDescribe().fields.getMap();
            for (String fieldName : fieldMap.keySet()) {
                DescribeFieldResult fr = fieldMap.get(fieldName).getDescribe();
                if (fr.isAccessible()) {
                    Boolean isRequired = (!fr.isNillable() && fr.isCreateable() && !fr.isDefaultedOnCreate());
                    Map<String, Object> fieldInfo = new Map<String, Object>{
                        'label' => fr.getLabel(),
                        'value' => fr.getName(),
                        'type' => String.valueOf(fr.getType()).toLowerCase(),
                        'required' => isRequired
                    };

                    if (fr.getType() == DisplayType.PICKLIST) {
                        List<Map<String, String>> picklistValues = new List<Map<String, String>>();
                        for (Schema.PicklistEntry entry : fr.getPicklistValues()) {
                            if (entry.isActive()) {
                                picklistValues.add(new Map<String, String>{
                                    'label' => entry.getLabel(),
                                    'value' => entry.getValue()
                                });
                            }
                        }
                        fieldInfo.put('picklistValues', picklistValues);
                    }
                    options.add(fieldInfo);
                }
            }
        } catch (Exception e) {
            System.debug('Error fetching fields: ' + e.getMessage());
        }
        return options;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getAllObjects() {
        List<Map<String, String>> results = new List<Map<String, String>>();
        Set<String> allowedStandardObjects = new Set<String>{'Account', 'Contact', 'Lead', 'Opportunity', 'Case', 'Campaign', 'Product2', 'Pricebook2', 'Order', 'Contract', 'Asset', 'Task', 'Event'};
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
        for (Schema.SObjectType sobjType : gd.values()) {
            Schema.DescribeSObjectResult describe = sobjType.getDescribe();
            String name = describe.getName();
            if ((describe.isCustom() || allowedStandardObjects.contains(name)) &&
                describe.isQueryable() && describe.isCreateable() && describe.isUpdateable() && 
                !describe.isCustomSetting() && !name.endsWith('Share') && !name.endsWith('History') && 
                !name.endsWith('Feed') && !name.endsWith('ChangeEvent') && !name.endsWith('__mdt') && 
                !name.endsWith('__x')) {
                results.add(new Map<String, String>{
                    'label' => describe.getLabel(),
                    'value' => name
                });
            }
        }
        return results;
    }

    @AuraEnabled
    public static List<Map<String, String>> getSlackChannels() {
        try {
            Connection__c slackConn = [SELECT Token__c FROM Connection__c WHERE Type__c = 'Slack' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://slack.com/api/conversations.list?types=public_channel,private_channel');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + slackConn.Token__c);

            Http http = new Http();
            HttpResponse res = http.send(req);
            
            List<Map<String, String>> options = new List<Map<String, String>>();
            if (res.getStatusCode() == 200) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                if (body.get('ok') == true) {
                    List<Object> channels = (List<Object>) body.get('channels');
                    for (Object chObj : channels) {
                        Map<String, Object> ch = (Map<String, Object>) chObj;
                        options.add(new Map<String, String>{
                            'label' => '#' + (String) ch.get('name'),
                            'value' => (String) ch.get('id')
                        });
                    }
                }
            }
            return options;
        } catch (Exception e) {
            return new List<Map<String, String>>();
        }
    }

    @AuraEnabled
    public static List<Map<String, String>> getSlackUsers() {
        try {
            Connection__c slackConn = [SELECT Token__c FROM Connection__c WHERE Type__c = 'Slack' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://slack.com/api/users.list');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + slackConn.Token__c);

            Http http = new Http();
            HttpResponse res = http.send(req);
            
            List<Map<String, String>> options = new List<Map<String, String>>();
            if (res.getStatusCode() == 200) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                if (body.get('ok') == true) {
                    List<Object> members = (List<Object>) body.get('members');
                    for (Object memObj : members) {
                        Map<String, Object> mem = (Map<String, Object>) memObj;
                        Boolean isBot = (Boolean) mem.get('is_bot');
                        if (isBot == null || !isBot) {
                            String realName = (String) mem.get('real_name');
                            String name = (String) mem.get('name');
                            String displayName = String.isNotBlank(realName) ? realName : name;
                            options.add(new Map<String, String>{
                                'label' => '@' + displayName,
                                'value' => (String) mem.get('id')
                            });
                        }
                    }
                }
            }
            return options;
        } catch (Exception e) {
            return new List<Map<String, String>>();
        }
    }
    /**
     * Debug method - tests the full Slack Invite flow for a given email and channel.
     * Call via Anonymous Apex: SyncForceController.testSlackInvite('test@example.com', 'C12345');
     */
    @AuraEnabled
    public static Map<String, String> testSlackInvite(String email, String channelId) {
        Map<String, String> result = new Map<String, String>();
        try {
            Connection__c slackConn = [SELECT Token__c FROM Connection__c WHERE Type__c = 'Slack' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
            String token = slackConn.Token__c;
            result.put('token_prefix', token.left(12) + '...');
            
            // Step 1: Lookup user by email
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://slack.com/api/users.lookupByEmail?email=' + EncodingUtil.urlEncode(email, 'UTF-8'));
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + token);
            HttpResponse res = new Http().send(req);
            
            result.put('lookup_status', String.valueOf(res.getStatusCode()));
            result.put('lookup_body', res.getBody().left(500));
            
            if (res.getStatusCode() == 200) {
                Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                if (responseMap.get('ok') == true) {
                    Map<String, Object> userMap = (Map<String, Object>) responseMap.get('user');
                    String userId = (String) userMap.get('id');
                    result.put('user_id', userId);
                    
                    // Step 2: Invite to channel
                    HttpRequest req2 = new HttpRequest();
                    req2.setEndpoint('https://slack.com/api/conversations.invite');
                    req2.setMethod('POST');
                    req2.setHeader('Authorization', 'Bearer ' + token);
                    req2.setHeader('Content-Type', 'application/json; charset=utf-8');
                    req2.setBody(JSON.serialize(new Map<String, String>{ 'channel' => channelId, 'users' => userId }));
                    HttpResponse res2 = new Http().send(req2);
                    result.put('invite_status', String.valueOf(res2.getStatusCode()));
                    result.put('invite_body', res2.getBody().left(500));
                } else {
                    result.put('lookup_error', (String) responseMap.get('error'));
                }
            }
        } catch (Exception e) {
            result.put('exception', e.getMessage());
        }
        return result;
    }

    @AuraEnabled
    public static List<Map<String, String>> getGoogleDriveFolders() {
        List<Map<String, String>> options = new List<Map<String, String>>();
        try {
            Connection__c conn = [SELECT Id, Token__c, Refresh_Token__c FROM Connection__c WHERE Type__c = 'Google Drive' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
            
            String token = conn.Token__c;
            HttpResponse res = fetchFoldersRequest(token);
            
            if (res.getStatusCode() == 401 && String.isNotBlank(conn.Refresh_Token__c) && !conn.Refresh_Token__c.startsWith('mock_')) {
                token = SyncForceEngine.refreshGoogleDriveToken(conn.Id);
                res = fetchFoldersRequest(token);
            }
            
            SyncForceEngine.updateRefreshedConnections();
            
            if (res.getStatusCode() == 200) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> files = (List<Object>) body.get('files');
                if (files != null) {
                    for (Object fileObj : files) {
                        Map<String, Object> f = (Map<String, Object>) fileObj;
                        options.add(new Map<String, String>{
                            'label' => (String) f.get('name'),
                            'value' => (String) f.get('id')
                        });
                    }
                }
            } else {
                System.debug('Google Drive folder query failed: ' + res.getStatusCode() + ' ' + res.getBody());
                options.add(new Map<String, String>{
                    'label' => 'Mock Salesforce Uploads Folder',
                    'value' => 'mock_folder_123'
                });
            }
        } catch (Exception e) {
            System.debug('Error getting Google Drive folders: ' + e.getMessage());
            options.add(new Map<String, String>{
                'label' => 'Mock Salesforce Uploads Folder',
                'value' => 'mock_folder_123'
            });
        }
        return options;
    }

    private static HttpResponse fetchFoldersRequest(String token) {
        HttpRequest req = new HttpRequest();
        String query = 'mimeType=\'application/vnd.google-apps.folder\' and trashed=false';
        req.setEndpoint('https://www.googleapis.com/drive/v3/files?q=' + EncodingUtil.urlEncode(query, 'UTF-8') + '&fields=files(id,name)&pageSize=100');
        req.setMethod('GET');
        req.setHeader('Authorization', 'Bearer ' + token);
        
        Http http = new Http();
        return http.send(req);
    }

    /* ================================================================
       Shopify Sync Config — save object + field mapping as JSON
       ================================================================ */
    @AuraEnabled
    public static String saveShopifySyncConfig(String configJson) {
        try {
            // Find the active Shopify connection
            List<Connection__c> shopifyConns = [
                SELECT Id, Name, Type__c
                FROM Connection__c
                WHERE Type__c = 'Shopify' AND Status__c = 'Active'
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];

            Id connectionId = shopifyConns.isEmpty() ? null : shopifyConns[0].Id;

            // Delete any previous Shopify sync workflows to avoid duplicates
            List<Workflow__c> oldWfs = [SELECT Id FROM Workflow__c WHERE Trigger_App__c = 'Shopify'];
            if (!oldWfs.isEmpty()) {
                delete oldWfs;
            }

            // Parse and save each object mapping as Workflow__c records
            // Create THREE workflows per mapping: Record Creation, Record Update, Record Deletion
            List<Object> configList = (List<Object>) JSON.deserializeUntyped(configJson);
            List<Workflow__c> workflowsToInsert = new List<Workflow__c>();

            for (Object item : configList) {
                Map<String, Object> mapping = (Map<String, Object>) item;
                String sfObject      = (String) mapping.get('sfObject');
                String shopifyObject = (String) mapping.get('shopifyObject');
                String fieldMappings = JSON.serialize(mapping.get('fieldMappings'));

                // Workflow for Record Creation
                workflowsToInsert.add(new Workflow__c(
                    Name             = sfObject + ' ↔ ' + shopifyObject,
                    Trigger_App__c   = 'Shopify',
                    Action_App__c    = 'Salesforce',
                    Status__c        = 'Active',
                    Config_JSON__c   = fieldMappings,
                    Object_Name__c   = sfObject,
                    Connection__c    = connectionId,
                    Trigger_Type__c  = 'Record Creation'
                ));

                // Workflow for Record Update
                workflowsToInsert.add(new Workflow__c(
                    Name             = sfObject + ' ↔ ' + shopifyObject,
                    Trigger_App__c   = 'Shopify',
                    Action_App__c    = 'Salesforce',
                    Status__c        = 'Active',
                    Config_JSON__c   = fieldMappings,
                    Object_Name__c   = sfObject,
                    Connection__c    = connectionId,
                    Trigger_Type__c  = 'Record Update'
                ));

                // Workflow for Record Deletion
                workflowsToInsert.add(new Workflow__c(
                    Name             = sfObject + ' ↔ ' + shopifyObject,
                    Trigger_App__c   = 'Shopify',
                    Action_App__c    = 'Salesforce',
                    Status__c        = 'Active',
                    Config_JSON__c   = fieldMappings,
                    Object_Name__c   = sfObject,
                    Connection__c    = connectionId,
                    Trigger_Type__c  = 'Record Deletion'
                ));
            }

            if (!workflowsToInsert.isEmpty()) {
                insert workflowsToInsert;

                // Run initial sync for existing Salesforce records (limit to 10 records per object)
                for (Workflow__c wf : workflowsToInsert) {
                    if (wf.Trigger_Type__c == 'Record Creation') {
                        try {
                            String query = 'SELECT Id FROM ' + wf.Object_Name__c + ' LIMIT 10';
                            List<SObject> records = Database.query(query);
                            List<Id> recordIds = new List<Id>();
                            for (SObject r : records) {
                                recordIds.add(r.Id);
                            }
                            if (!recordIds.isEmpty()) {
                                SyncForceEngine.initialSync(wf.Id, recordIds);
                            }
                        } catch (Exception queryEx) {
                            System.debug('Error querying for initial sync on ' + wf.Object_Name__c + ': ' + queryEx.getMessage());
                        }
                    }
                }
            }

            return 'Success';
        } catch (Exception e) {
            throw new AuraHandledException('Failed to save Shopify sync config: ' + e.getMessage());
        }
    }
}