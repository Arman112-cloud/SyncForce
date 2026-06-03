public with sharing class GoogleOAuthCallbackController {

    public String authorizationCode { get; set; }
    public String tokenResponse { get; set; }

    public GoogleOAuthCallbackController() {

        authorizationCode =
            ApexPages.currentPage()
                .getParameters()
                .get('code');

        if(String.isNotBlank(authorizationCode)) {

            tokenResponse =
                GoogleCalendarController.exchangeCodeForToken(
                    authorizationCode
                );

            Map<String, Object> tokenMap =
                (Map<String, Object>) JSON.deserializeUntyped(
                    tokenResponse
                );

            String accessToken =
                (String) tokenMap.get('access_token');

            String refreshToken =
                (String) tokenMap.get('refresh_token');
        }
    }
}