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
            }
            if (state.contains('_')) {
                List<String> parts = state.split('_');
                if (parts.size() > 1) {
                    connectionId = parts[1];
                }
            }
        }

        try {
            if (provider == 'Google Drive') {
                exchangeGoogleDrive(code, connectionId);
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