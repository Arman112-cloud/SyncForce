public with sharing class GoogleCalendarMockConsentController {
    public String status { get; set; }
    public String errorMessage { get; set; }
    public String email { get; set; }

    public GoogleCalendarMockConsentController() {
        status = '';
        errorMessage = '';
        email = UserInfo.getUserEmail();
    }

    public PageReference handleAuthorize() {
        try {
            if (String.isBlank(email)) {
                status = 'Error';
                errorMessage = 'Please provide a valid email.';
                return null;
            }
            
            // Query or create Google Connection record
            Google_Connection__c conn;
            List<Google_Connection__c> existing = [
                SELECT Id FROM Google_Connection__c 
                WHERE User__c = :UserInfo.getUserId() LIMIT 1
            ];
            
            if (!existing.isEmpty()) {
                conn = existing[0];
            } else {
                conn = new Google_Connection__c();
                conn.User__c = UserInfo.getUserId();
            }
            
            conn.Name = 'Google Calendar - ' + UserInfo.getName();
            conn.Google_Email__c = email;
            conn.Access_Token__c = 'mock_calendar_token_' + DateTime.now().getTime();
            conn.Refresh_Token__c = 'mock_calendar_refresh_token';
            conn.Status__c = 'Connected';
            conn.Token_Expiry__c = System.now().addSeconds(3600);
            
            upsert conn;
            status = 'Success';
        } catch(Exception e) {
            status = 'Error';
            errorMessage = e.getMessage();
        }
        return null;
    }
}
