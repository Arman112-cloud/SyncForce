public class JiraOAuthMockConsentController {
    public String nickname { get; set; }
    public String baseUrl { get; set; }
    public String email { get; set; }
    public String apiToken { get; set; }
    public String status { get; set; }
    public String errorMessage { get; set; }

    public JiraOAuthMockConsentController() {
        status = '';
        errorMessage = '';
        nickname = 'Atlassian Cloud';
        email = 'jira.dev@syncforce.com';
        baseUrl = 'https://syncforce.atlassian.net';
        apiToken = 'mock_jira_token_123';
    }

    public PageReference handleAuthorize() {
        try {
            if (String.isBlank(nickname) || String.isBlank(email) || String.isBlank(apiToken) || String.isBlank(baseUrl)) {
                status = 'Error';
                errorMessage = 'Please fill in all connection details.';
                return null;
            }
            SyncForceController.saveJiraConnection(nickname, email, apiToken, baseUrl);
            status = 'Success';
        } catch(Exception e) {
            status = 'Error';
            errorMessage = e.getMessage();
        }
        return null;
    }
}
