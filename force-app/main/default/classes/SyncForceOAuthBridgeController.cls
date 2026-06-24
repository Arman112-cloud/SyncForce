public class SyncForceOAuthBridgeController {
    /**
     * Page action — immediately redirects to the external OAuth URL
     * passed as the 'authUrl' query parameter.
     * 
     * This page is loaded via frontdoor.jsp which establishes the VF domain
     * session BEFORE this redirect. When the OAuth provider (Google/Slack/Jira)
     * redirects back to the SyncForceCallback VF page, the session is already
     * established — no Salesforce login prompt.
     */
    public PageReference redirect() {
        String authUrl = ApexPages.currentPage().getParameters().get('authUrl');
        if (String.isNotBlank(authUrl)) {
            PageReference pr = new PageReference(authUrl);
            pr.setRedirect(true);
            return pr;
        }
        return null;
    }
}
