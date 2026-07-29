public with sharing class SyncForceCallbackController {
    
    public String status {get;set;}
    public String message {get;set;}
    public String provider {get;set;}
    
    // Developer Credentials
    private static final String SLACK_CLIENT_ID = '8689191953843.11083081351573';
    private static final String SLACK_CLIENT_SECRET = '03932b03d25f92a37dfb53373d919555';

    public SyncForceCallbackController() {
        status = 'Processing';
        message = 'Authenticating...';
    }

    public void handleCallback() {
        Map<String, String> params = ApexPages.currentPage().getParameters();
        String code = params.get('code');
        String state = params.get('state');
        String error = params.get('error');
        
        if (String.isNotBlank(error)) {
            status = 'Error';
            message = 'OAuth returned an error: ' + error;
            return;
        }

        if (String.isBlank(code)) {
            status = 'Error';
            message = 'No authorization code found in the request.';
            return;
        }

        String connectionId = null;
        provider = 'Slack';
        if (String.isNotBlank(state)) {
            if (state.startsWith('GoogleDrive')) {
                provider = 'Google Drive';
            } else if (state.startsWith('GoogleCalendar')) {
                provider = 'Google Calendar';
            } else if (state.startsWith('Jira')) {
                provider = 'Jira';
            } else if (state.startsWith('Shopify')) {
                provider = 'Shopify';
            }
            if (state.contains('_')) {
                List<String> parts = state.split('_');
                if (parts.size() > 1) {
                    connectionId = parts[1];
                }
            }
        } else if (String.isNotBlank(params.get('shop'))) {
            provider = 'Shopify';
        }

        try {
            if (provider == 'Google Drive') {
                exchangeGoogleDrive(code, connectionId);
            } else if (provider == 'Google Calendar') {
                exchangeGoogleCalendar(code, connectionId);
            } else if (provider == 'Jira') {
                exchangeJira(code, connectionId);
            } else if (provider == 'Shopify') {
                exchangeShopify(code, connectionId, params.get('shop'));
            } else {
                exchange(code, connectionId);
            }
            status = 'Success';
            message = 'Connection successful! You can close this window.';
        } catch (Exception e) {
            status = 'Error';
            message = 'Authentication failed: ' + e.getMessage();
            System.debug('OAuth Error: ' + e.getMessage() + ' at ' + e.getStackTraceString());
        }
    }

    private void exchange(String code, String connectionId) {
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + '/apex/SyncForceCallback';
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://slack.com/api/oauth.v2.access');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        
        String body = 'client_id=' + EncodingUtil.urlEncode(SLACK_CLIENT_ID, 'UTF-8') +
                     '&client_secret=' + EncodingUtil.urlEncode(SLACK_CLIENT_SECRET, 'UTF-8') +
                     '&code=' + EncodingUtil.urlEncode(code, 'UTF-8') +
                     '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8');
        
        req.setBody(body);
        
        Http h = new Http();
        HttpResponse response = h.send(req);
        
        if (response.getStatusCode() != 200) {
            throw new CalloutException('HTTP Error ' + response.getStatusCode() + ': ' + response.getStatus());
        }

        Map<String, Object> responseData = (Map<String, Object>) JSON.deserializeUntyped(response.getBody());
        if (responseData.get('ok') == true) {
            String token = (String) responseData.get('access_token');
            
            // Get the human user ID who authorized the installation and their user token
            String authedUserId = null;
            String userToken = null;
            if (responseData.containsKey('authed_user')) {
                Map<String, Object> authedUser = (Map<String, Object>) responseData.get('authed_user');
                if (authedUser != null) {
                    if (authedUser.containsKey('id')) {
                        authedUserId = (String) authedUser.get('id');
                    }
                    if (authedUser.containsKey('access_token')) {
                        userToken = (String) authedUser.get('access_token');
                    }
                }
            }
            
            // Fetch real account info using the human's user ID
            Map<String, String> identity = fetchSlackIdentity(token, authedUserId);
            saveToken('Slack', token, userToken, identity.get('workspace'), identity.get('email'), connectionId);
        } else {
            throw new CalloutException('Slack Error: ' + responseData.get('error'));
        }
    }

    private Map<String, String> fetchSlackIdentity(String token, String authedUserId) {
        Map<String, String> result = new Map<String, String>{ 'workspace' => 'Unknown Workspace', 'email' => 'user@unknown.com' };
        try {
            // 1. Call auth.test to get team name
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://slack.com/api/auth.test');
            req.setMethod('POST');
            req.setHeader('Authorization', 'Bearer ' + token);
            
            Http h = new Http();
            HttpResponse res = h.send(req);
            
            if (res.getStatusCode() == 200) {
                Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                if (data.get('ok') == true) {
                    String team = (String) data.get('team');
                    result.put('workspace', team);
                    
                    // 2. Call users.info to retrieve the actual human user's email address
                    String targetUserId = String.isNotBlank(authedUserId) ? authedUserId : (String) data.get('user_id');
                    
                    HttpRequest req2 = new HttpRequest();
                    req2.setEndpoint('https://slack.com/api/users.info?user=' + EncodingUtil.urlEncode(targetUserId, 'UTF-8'));
                    req2.setMethod('GET');
                    req2.setHeader('Authorization', 'Bearer ' + token);
                    
                    HttpResponse res2 = h.send(req2);
                    if (res2.getStatusCode() == 200) {
                        Map<String, Object> data2 = (Map<String, Object>) JSON.deserializeUntyped(res2.getBody());
                        if (data2.get('ok') == true) {
                            Map<String, Object> userMap = (Map<String, Object>) data2.get('user');
                            if (userMap != null) {
                                Map<String, Object> profileMap = (Map<String, Object>) userMap.get('profile');
                                if (profileMap != null && profileMap.containsKey('email')) {
                                    result.put('email', (String) profileMap.get('email'));
                                }
                            }
                        }
                    }
                }
            }
        } catch (Exception e) {
            System.debug('Error fetching identity: ' + e.getMessage());
        }
        return result;
    }

    private void exchangeGoogleDrive(String code, String connectionId) {
        SyncForce_App_Setting__mdt driveSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        if (driveSetting == null) {
            throw new CalloutException('Google Drive configuration is missing in Custom Metadata.');
        }

        String clientId = driveSetting.Client_ID__c;
        String clientSecret = driveSetting.Client_Secret__c;
        String redirectPath = driveSetting.Redirect_URI_Path__c != null ? driveSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://oauth2.googleapis.com/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');

        String body = 'code=' + EncodingUtil.urlEncode(code, 'UTF-8') +
                      '&client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode(clientSecret, 'UTF-8') +
                      '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
                      '&grant_type=authorization_code';
        req.setBody(body);

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() != 200) {
            throw new CalloutException('Google Drive Token Exchange HTTP Error ' + res.getStatusCode() + ': ' + res.getBody());
        }

        Map<String, Object> responseData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        String accessToken = (String) responseData.get('access_token');
        String refreshToken = (String) responseData.get('refresh_token');

        // Fetch User Identity from Google UserInfo endpoint
        HttpRequest userReq = new HttpRequest();
        userReq.setEndpoint('https://www.googleapis.com/oauth2/v2/userinfo');
        userReq.setMethod('GET');
        userReq.setHeader('Authorization', 'Bearer ' + accessToken);

        HttpResponse userRes = h.send(userReq);
        String name = 'Google Drive Storage';
        String email = 'user@googledrive.com';
        if (userRes.getStatusCode() == 200) {
            Map<String, Object> userMap = (Map<String, Object>) JSON.deserializeUntyped(userRes.getBody());
            if (userMap.containsKey('name')) {
                name = (String) userMap.get('name');
            }
            if (userMap.containsKey('email')) {
                email = (String) userMap.get('email');
            }
        }

        // Save Google Drive connection
        saveToken('Google Drive', accessToken, refreshToken, name, email, connectionId);
    }

    private void exchangeJira(String code, String connectionId) {
        SyncForce_App_Setting__mdt jiraSetting = SyncForce_App_Setting__mdt.getInstance('Jira');
        if (jiraSetting == null) {
            throw new CalloutException('Jira configuration is missing in Custom Metadata.');
        }

        String clientId     = jiraSetting.Client_ID__c;
        String clientSecret = jiraSetting.Client_Secret__c;
        String redirectPath = jiraSetting.Redirect_URI_Path__c != null
                                ? jiraSetting.Redirect_URI_Path__c
                                : '/apex/SyncForceCallback';
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;

        // Step 1: Exchange authorization code for tokens
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://auth.atlassian.com/oauth/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(new Map<String, String>{
            'grant_type'    => 'authorization_code',
            'client_id'     => clientId,
            'client_secret' => clientSecret,
            'code'          => code,
            'redirect_uri'  => vfPageUrl
        }));

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() != 200) {
            throw new CalloutException('Jira Token Exchange Error ' + res.getStatusCode() + ': ' + res.getBody());
        }

        Map<String, Object> tokenData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        String accessToken  = (String) tokenData.get('access_token');
        String refreshToken = (String) tokenData.get('refresh_token');

        // Step 2: Fetch real user identity from /me
        HttpRequest meReq = new HttpRequest();
        meReq.setEndpoint('https://api.atlassian.com/me');
        meReq.setMethod('GET');
        meReq.setHeader('Authorization', 'Bearer ' + accessToken);
        meReq.setHeader('Accept', 'application/json');

        HttpResponse meRes = h.send(meReq);

        String accountName  = 'Atlassian Cloud';
        String accountEmail = 'user@atlassian.com';

        if (meRes.getStatusCode() == 200) {
            Map<String, Object> meData = (Map<String, Object>) JSON.deserializeUntyped(meRes.getBody());
            if (meData.containsKey('displayName')) {
                accountName = (String) meData.get('displayName');
            }
            if (meData.containsKey('email')) {
                accountEmail = (String) meData.get('email');
            }
        }

        // Step 3: Fetch Atlassian cloudId from accessible-resources (required for Jira REST API)
        HttpRequest sitesReq = new HttpRequest();
        sitesReq.setEndpoint('https://api.atlassian.com/oauth/token/accessible-resources');
        sitesReq.setMethod('GET');
        sitesReq.setHeader('Authorization', 'Bearer ' + accessToken);
        sitesReq.setHeader('Accept', 'application/json');

        HttpResponse sitesRes = h.send(sitesReq);
        String cloudId  = '';
        String cloudUrl = '';

        if (sitesRes.getStatusCode() == 200) {
            List<Object> sites = (List<Object>) JSON.deserializeUntyped(sitesRes.getBody());
            if (!sites.isEmpty()) {
                Map<String, Object> site = (Map<String, Object>) sites[0];
                cloudId  = (String) site.get('id');
                cloudUrl = (String) site.get('url');
            }
        }

        saveToken('Jira', accessToken, refreshToken, accountName, accountEmail, connectionId);

        // Store cloudId in Instance_URL__c for later Jira API calls
        if (String.isNotBlank(cloudId)) {
            Connection__c conn = [SELECT Id, Instance_URL__c FROM Connection__c
                                  WHERE Type__c = 'Jira' AND Status__c = 'Active'
                                  ORDER BY LastModifiedDate DESC LIMIT 1];
            conn.Instance_URL__c = cloudId;
            update conn;
        }
    }


    private void exchangeShopify(String code, String connectionId, String shop) {
        // MOCK MODE FOR TESTING
        if (code == 'mock_oauth_code') {
            if (String.isNotBlank(connectionId)) {
                Connection__c conn = [SELECT Id FROM Connection__c WHERE Id = :connectionId LIMIT 1];
                conn.Token__c = 'mock_shopify_token_12345';
                conn.Instance_URL__c = shop; // Store the shop domain here
                conn.Status__c = 'Active';
                update conn;
            } else {
                Connection__c conn = new Connection__c(
                    Name = 'Shopify Connection',
                    Type__c = 'Shopify',
                    Token__c = 'mock_shopify_token_12345',
                    Instance_URL__c = shop,
                    Status__c = 'Active'
                );
                insert conn;
            }
            return;
        }

        SyncForce_App_Setting__mdt shopifySetting = SyncForce_App_Setting__mdt.getInstance('Shopify');
        if (shopifySetting == null) {
            throw new CalloutException('Shopify configuration is missing in Custom Metadata.');
        }

        String clientId     = shopifySetting.Client_ID__c;
        String clientSecret = shopifySetting.Client_Secret__c;

        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://' + shop + '/admin/oauth/access_token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        
        req.setBody(JSON.serialize(new Map<String, String>{
            'client_id' => clientId,
            'client_secret' => clientSecret,
            'code' => code
        }));

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() != 200) {
            throw new CalloutException('Shopify Token Exchange Error ' + res.getStatusCode() + ': ' + res.getBody());
        }

        Map<String, Object> tokenData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        String accessToken  = (String) tokenData.get('access_token');
        
        // Fetch real shop name and email to avoid email validation errors in Salesforce
        String shopEmail = 'shopify@' + shop;
        String shopName = shop;
        try {
            HttpRequest shopReq = new HttpRequest();
            shopReq.setEndpoint('https://' + shop + '/admin/api/2024-01/shop.json');
            shopReq.setMethod('GET');
            shopReq.setHeader('X-Shopify-Access-Token', accessToken);
            shopReq.setHeader('Content-Type', 'application/json');

            HttpResponse shopRes = h.send(shopReq);
            if (shopRes.getStatusCode() == 200) {
                Map<String, Object> shopData = (Map<String, Object>) JSON.deserializeUntyped(shopRes.getBody());
                if (shopData.containsKey('shop')) {
                    Map<String, Object> shopObj = (Map<String, Object>) shopData.get('shop');
                    if (shopObj.containsKey('email')) {
                        shopEmail = (String) shopObj.get('email');
                    }
                    if (shopObj.containsKey('name')) {
                        shopName = (String) shopObj.get('name');
                    }
                }
            }
        } catch (Exception e) {
            System.debug('Error fetching shop info: ' + e.getMessage());
        }

        // Save connection
        saveToken('Shopify', accessToken, null, shopName, shopEmail, connectionId);
        
        // Update instance URL to shop domain
        Connection__c conn = [SELECT Id, Instance_URL__c FROM Connection__c 
                              WHERE Type__c = 'Shopify' AND Account_Name__c = :shopName 
                              ORDER BY LastModifiedDate DESC LIMIT 1];
        conn.Instance_URL__c = shop;
        update conn;
    }

    private void exchangeGoogleCalendar(String code, String connectionId) {
        SyncForce_App_Setting__mdt calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleCalendar');
        if (calSetting == null) {
            calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        }
        if (calSetting == null) {
            throw new CalloutException('Google Calendar configuration is missing in Custom Metadata.');
        }

        String clientId = calSetting.Client_ID__c;
        String clientSecret = calSetting.Client_Secret__c;
        String redirectPath = calSetting.Redirect_URI_Path__c != null ? calSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        String vfPageUrl = Url.getOrgDomainUrl().toExternalForm() + redirectPath;

        // Exchange authorization code for tokens
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://oauth2.googleapis.com/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');

        String body = 'code=' + EncodingUtil.urlEncode(code, 'UTF-8') +
                      '&client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode(clientSecret, 'UTF-8') +
                      '&redirect_uri=' + EncodingUtil.urlEncode(vfPageUrl, 'UTF-8') +
                      '&grant_type=authorization_code';
        req.setBody(body);

        Http h = new Http();
        HttpResponse res = h.send(req);

        if (res.getStatusCode() != 200) {
            throw new CalloutException('Google Calendar Token Exchange Error ' + res.getStatusCode() + ': ' + res.getBody());
        }

        Map<String, Object> responseData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        String accessToken = (String) responseData.get('access_token');
        String refreshToken = (String) responseData.get('refresh_token');

        // Fetch user identity from Google UserInfo endpoint
        HttpRequest userReq = new HttpRequest();
        userReq.setEndpoint('https://www.googleapis.com/oauth2/v2/userinfo');
        userReq.setMethod('GET');
        userReq.setHeader('Authorization', 'Bearer ' + accessToken);

        HttpResponse userRes = h.send(userReq);
        String name = 'Google User';
        String email = 'user@google.com';
        if (userRes.getStatusCode() == 200) {
            Map<String, Object> userMap = (Map<String, Object>) JSON.deserializeUntyped(userRes.getBody());
            if (userMap.containsKey('name')) {
                name = (String) userMap.get('name');
            }
            if (userMap.containsKey('email')) {
                email = (String) userMap.get('email');
            }
        }

        // Save as Google_Connection__c (same object GoogleCalendarController uses)
        Google_Connection__c conn;
        if (String.isNotBlank(connectionId)) {
            try {
                conn = [SELECT Id FROM Google_Connection__c WHERE Id = :connectionId LIMIT 1];
            } catch (Exception e) {
                conn = new Google_Connection__c();
            }
        } else {
            // Check for existing connection and update it
            List<Google_Connection__c> existing = [SELECT Id FROM Google_Connection__c 
                                                    WHERE OwnerId = :UserInfo.getUserId() 
                                                    ORDER BY LastModifiedDate DESC LIMIT 1];
            if (!existing.isEmpty()) {
                conn = existing[0];
            } else {
                conn = new Google_Connection__c();
            }
        }

        conn.Name = name;
        conn.Status__c = 'Connected';
        conn.Access_Token__c = accessToken;
        conn.Refresh_Token__c = String.isNotBlank(refreshToken) ? refreshToken : '';
        conn.Google_Email__c = email;
        conn.User__c = UserInfo.getUserId();
        conn.Token_Expiry__c = System.now().addSeconds(3599);
        upsert conn;

        // Also save a generic Connection__c record so the SyncForce Dashboard UI detects the success
        saveToken('Google Calendar', accessToken, refreshToken, name, email, connectionId);
    }
    private void saveToken(String type, String token, String userToken, String accountName, String accountEmail, String connectionId) {
        Connection__c conn;
        if (String.isNotBlank(connectionId)) {
            try {
                conn = [SELECT Id, Name, Type__c, Token__c, Refresh_Token__c, Status__c, Auth_Type__c, Account_Name__c, Account_Email__c 
                        FROM Connection__c WHERE Id = :connectionId LIMIT 1];
            } catch (Exception e) {
                conn = new Connection__c();
            }
        } else {
            conn = new Connection__c();
        }
        
        conn.Name = type + ' - ' + accountName;
        conn.Type__c = type;
        conn.Token__c = token;
        if (String.isNotBlank(userToken)) {
            conn.Refresh_Token__c = userToken;
        }
        conn.Status__c = 'Active';
        conn.Auth_Type__c = 'Token';
        conn.Account_Name__c = accountName;
        conn.Account_Email__c = accountEmail;
        upsert conn;
    }
}