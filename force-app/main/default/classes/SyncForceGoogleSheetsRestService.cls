@RestResource(urlMapping='/GoogleSheetsSync/*')
global class SyncForceGoogleSheetsRestService {

    @HttpPost
    global static void syncSheet() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;
        
        try {
            String reqBody = req.requestBody.toString();
            Map<String, Object> params = (Map<String, Object>) JSON.deserializeUntyped(reqBody);
            String syncIdStr = (String) params.get('syncId');
            if (String.isBlank(syncIdStr)) {
                res.statusCode = 400;
                res.responseBody = Blob.valueOf('Missing syncId parameter.');
                return;
            }
            
            Id syncId = (Id) syncIdStr;
            SyncForceGoogleSheetsEngine.syncSheetToSalesforce(syncId);
            
            res.statusCode = 200;
            res.responseBody = Blob.valueOf('Success');
        } catch (Exception e) {
            System.debug('GoogleSheetsSync Webhook Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
            res.statusCode = 500;
            res.responseBody = Blob.valueOf('Error: ' + e.getMessage());
        }
    }
}