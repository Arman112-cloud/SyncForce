public with sharing class GoogleCalendarController {
    
    public static Boolean isTriggerDisabled = false;
	
	@AuraEnabled
	public static String getGoogleAuthUrl() {

		SyncForce_App_Setting__mdt calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleCalendar');
		if (calSetting == null) {
			// Fallback to GoogleDrive settings if GoogleCalendar not yet created
			calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
		}

		String clientId = calSetting.Client_ID__c;
		String redirectPath = calSetting.Redirect_URI_Path__c != null ? calSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
		String redirectUri = Url.getOrgDomainUrl().toExternalForm() + redirectPath;

		String scope =
			'https://www.googleapis.com/auth/calendar';

		String authUrl =
			'https://accounts.google.com/o/oauth2/v2/auth'
			+ '?client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8')
			+ '&redirect_uri=' + EncodingUtil.urlEncode(redirectUri, 'UTF-8')
			+ '&response_type=code'
			+ '&access_type=offline'
			+ '&prompt=select_account%20consent'
			+ '&scope=' + EncodingUtil.urlEncode(scope, 'UTF-8');

		return authUrl;
	}

    @AuraEnabled
    public static Google_Connection__c getConnectionStatus() {
        List<Google_Connection__c> existingConnections = [
            SELECT Id, Name, Status__c, Google_Email__c, Access_Token__c, Refresh_Token__c, Token_Expiry__c
            FROM Google_Connection__c
            WHERE User__c = :UserInfo.getUserId()
            LIMIT 1
        ];
        if (!existingConnections.isEmpty()) {
            return existingConnections[0];
        }
        return null;
    }
    
    @AuraEnabled
    public static void disconnectCalendar() {
        List<Google_Connection__c> existingConnections = [
            SELECT Id
            FROM Google_Connection__c
            WHERE User__c = :UserInfo.getUserId()
        ];
        if (!existingConnections.isEmpty()) {
            delete existingConnections;
        }
    }
    
    @AuraEnabled
    public static String getCalendars() {
        Google_Connection__c conn = getConnectionStatus();
        if (conn == null) {
            return getMockCalendars();
        }
        
        if (conn.Access_Token__c != null && conn.Access_Token__c.startsWith('mock_')) {
            return getMockCalendars();
        }
        
        try {
            Boolean tokenRefreshed = false;
            String token = conn.Access_Token__c;
            if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                token = refreshCalendarToken(conn);
                tokenRefreshed = true;
            }
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://www.googleapis.com/calendar/v3/users/me/calendarList');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + token);
            
            HttpResponse res = new Http().send(req);
            String responseBody;
            Boolean success = false;
            
            if (res.getStatusCode() == 200) {
                responseBody = res.getBody();
                success = true;
            } else if (res.getStatusCode() == 401) {
                token = refreshCalendarToken(conn);
                tokenRefreshed = true;
                req.setHeader('Authorization', 'Bearer ' + token);
                res = new Http().send(req);
                if (res.getStatusCode() == 200) {
                    responseBody = res.getBody();
                    success = true;
                }
            }
            
            if (tokenRefreshed && conn.Id != null) {
                update conn;
            }
            
            if (success) {
                return responseBody;
            }
            
            System.debug('Google Calendar API Error: Status=' + res.getStatusCode() + ' Body=' + res.getBody());
        } catch (Exception e) {
            System.debug('Google Calendar Callout Exception: ' + e.getMessage());
        }
        
        return getMockCalendars();
    }
    
    @AuraEnabled
    public static String getEvents(String calendarId) {
        try {
            List<Event> sfEvents = [
                SELECT Id, Subject, Description, Location, StartDateTime, EndDateTime, Google_Event_Id__c
                FROM Event
                WHERE Google_Event_Id__c != null
                ORDER BY StartDateTime ASC
                LIMIT 50
            ];
            
            Map<String, Object> responseMap = new Map<String, Object>();
            List<Map<String, Object>> items = new List<Map<String, Object>>();
            
            for (Event ev : sfEvents) {
                Map<String, Object> item = new Map<String, Object>();
                item.put('id', ev.Google_Event_Id__c);
                item.put('summary', ev.Subject);
                item.put('description', ev.Description);
                item.put('location', ev.Location);
                
                String startIso = ev.StartDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                String endIso = ev.EndDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                
                item.put('start', new Map<String, String>{ 'dateTime' => startIso });
                item.put('end', new Map<String, String>{ 'dateTime' => endIso });
                
                items.add(item);
            }
            
            responseMap.put('items', items);
            return JSON.serialize(responseMap);
        } catch (Exception e) {
            System.debug('Google Calendar Event Fetch Exception: ' + e.getMessage());
            return '{"items": []}';
        }
    }
    
    @AuraEnabled
    public static String createEvent(String calendarId, String title, String startDateTime, String endDateTime, String description, String location) {
        Google_Connection__c conn = getConnectionStatus();
        String googleEventId;
        String responseBody;
        Boolean tokenRefreshed = false;

        if (conn == null || (conn.Access_Token__c != null && conn.Access_Token__c.startsWith('mock_'))) {
            googleEventId = 'mock_ev_' + Integer.valueOf(Math.random() * 100000);
            responseBody = '{"id": "' + googleEventId + '", "status": "confirmed"}';
        } else {
            try {
                String token = conn.Access_Token__c;
                if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                    token = refreshCalendarToken(conn);
                    tokenRefreshed = true;
                }
                
                HttpRequest req = new HttpRequest();
                String calIdEsc = EncodingUtil.urlEncode(calendarId, 'UTF-8');
                req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/' + calIdEsc + '/events');
                req.setMethod('POST');
                req.setHeader('Authorization', 'Bearer ' + token);
                req.setHeader('Content-Type', 'application/json');
                
                Map<String, Object> eventBody = new Map<String, Object>();
                eventBody.put('summary', title);
                eventBody.put('description', description);
                eventBody.put('location', location);
                
                Map<String, String> startMap = new Map<String, String>{ 'dateTime' => startDateTime };
                Map<String, String> endMap = new Map<String, String>{ 'dateTime' => endDateTime };
                eventBody.put('start', startMap);
                eventBody.put('end', endMap);
                
                req.setBody(JSON.serialize(eventBody));
                
                HttpResponse res = new Http().send(req);
                if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                    responseBody = res.getBody();
                    Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
                    googleEventId = (String) respMap.get('id');
                } else if (res.getStatusCode() == 401) {
                    token = refreshCalendarToken(conn);
                    tokenRefreshed = true;
                    req.setHeader('Authorization', 'Bearer ' + token);
                    res = new Http().send(req);
                    if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                        responseBody = res.getBody();
                        Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
                        googleEventId = (String) respMap.get('id');
                    } else {
                        throw new CalloutException('Failed to create calendar event: ' + res.getBody());
                    }
                } else {
                    throw new CalloutException('Failed to create calendar event: ' + res.getBody());
                }
            } catch (Exception e) {
                System.debug('Google Calendar Event Create Exception: ' + e.getMessage());
                throw new AuraHandledException('Error creating event: ' + e.getMessage());
            }
        }

        // Perform all DML operations after the callout
        try {
            if (tokenRefreshed && conn != null && conn.Id != null) {
                update conn;
            }
            
            Datetime startDt = (Datetime) JSON.deserialize('"' + startDateTime + '"', Datetime.class);
            Datetime endDt = (Datetime) JSON.deserialize('"' + endDateTime + '"', Datetime.class);
            
            Event sfEvent = new Event(
                Subject = title,
                Description = description,
                Location = location,
                StartDateTime = startDt,
                EndDateTime = endDt,
                Google_Event_Id__c = googleEventId
            );
            
            // Bypass the Event standard trigger
            GoogleCalendarController.isTriggerDisabled = true;
            insert sfEvent;
            GoogleCalendarController.isTriggerDisabled = false;
        } catch (Exception e) {
            System.debug('Salesforce Event Record Create Exception: ' + e.getMessage());
            throw new AuraHandledException('Error creating Salesforce Event: ' + e.getMessage());
        }

        return responseBody;
    }
    
    @AuraEnabled
    public static void deleteEvent(String calendarId, String eventId) {
        Google_Connection__c conn = getConnectionStatus();
        Boolean isMock = (conn == null || (conn.Access_Token__c != null && conn.Access_Token__c.startsWith('mock_')) || (eventId != null && eventId.startsWith('mock_')));
        Boolean tokenRefreshed = false;
        
        if (!isMock) {
            try {
                String token = conn.Access_Token__c;
                if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                    token = refreshCalendarToken(conn);
                    tokenRefreshed = true;
                }
                
                HttpRequest req = new HttpRequest();
                String calIdEsc = EncodingUtil.urlEncode(calendarId, 'UTF-8');
                String evIdEsc = EncodingUtil.urlEncode(eventId, 'UTF-8');
                req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/' + calIdEsc + '/events/' + evIdEsc);
                req.setMethod('DELETE');
                req.setHeader('Authorization', 'Bearer ' + token);
                
                HttpResponse res = new Http().send(req);
                if (res.getStatusCode() == 401) {
                    token = refreshCalendarToken(conn);
                    tokenRefreshed = true;
                    req.setHeader('Authorization', 'Bearer ' + token);
                    res = new Http().send(req);
                }
                
                // If 404, try to delete on 'primary' first
                if (res.getStatusCode() == 404 && calendarId != 'primary') {
                    req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/primary/events/' + evIdEsc);
                    res = new Http().send(req);
                }
                
                // If still 404, try all other user calendars
                if (res.getStatusCode() == 404) {
                    List<String> otherCalendars = getCalendarIdsFromList(token);
                    for (String otherCal : otherCalendars) {
                        if (otherCal != calendarId && otherCal != 'primary') {
                            req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/' + EncodingUtil.urlEncode(otherCal, 'UTF-8') + '/events/' + evIdEsc);
                            res = new Http().send(req);
                            if (res.getStatusCode() == 200 || res.getStatusCode() == 204) {
                                break;
                            }
                        }
                    }
                }
                
                if (res.getStatusCode() != 204 && res.getStatusCode() != 200 && res.getStatusCode() != 404 && res.getStatusCode() != 410) {
                    throw new CalloutException('Failed to delete calendar event: ' + res.getBody());
                }
            } catch (Exception e) {
                System.debug('Google Calendar Event Delete Exception: ' + e.getMessage());
                throw new AuraHandledException('Error deleting event: ' + e.getMessage());
            }
        }

        // Perform all DML operations after the callout
        try {
            if (tokenRefreshed && conn != null && conn.Id != null) {
                update conn;
            }
            
            List<Event> sfEvents = [SELECT Id FROM Event WHERE Google_Event_Id__c = :eventId];
            if (!sfEvents.isEmpty()) {
                GoogleCalendarController.isTriggerDisabled = true;
                delete sfEvents;
                GoogleCalendarController.isTriggerDisabled = false;
            }
        } catch (Exception e) {
            System.debug('Salesforce Event Delete Exception: ' + e.getMessage());
            throw new AuraHandledException('Error deleting local event: ' + e.getMessage());
        }
    }
        
    public static List<String> getCalendarIdsFromList(String token) {
        List<String> calendarIds = new List<String>();
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('https://www.googleapis.com/calendar/v3/users/me/calendarList');
            req.setMethod('GET');
            req.setHeader('Authorization', 'Bearer ' + token);
            
            HttpResponse res = new Http().send(req);
            if (res.getStatusCode() == 200) {
                Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> items = (List<Object>) respMap.get('items');
                if (items != null) {
                    for (Object itemObj : items) {
                        Map<String, Object> item = (Map<String, Object>) itemObj;
                        String calId = (String) item.get('id');
                        if (String.isNotBlank(calId)) {
                            calendarIds.add(calId);
                        }
                    }
                }
            }
        } catch (Exception e) {
            System.debug('Error fetching calendar IDs: ' + e.getMessage());
        }
        return calendarIds;
    }
    
    @AuraEnabled
    public static String exchangeCodeForToken(String code) {
        
        SyncForce_App_Setting__mdt calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleCalendar');
        if (calSetting == null) {
            calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        }
        
        String clientId = calSetting.Client_ID__c;
        String clientSecret = calSetting.Client_Secret__c;
        String redirectPath = calSetting.Redirect_URI_Path__c != null ? calSetting.Redirect_URI_Path__c : '/apex/SyncForceCallback';
        String redirectUri = Url.getOrgDomainUrl().toExternalForm() + redirectPath;
        
        HttpRequest req = new HttpRequest();
        
        req.setEndpoint('https://oauth2.googleapis.com/token');
        
        req.setMethod('POST');
        
        req.setHeader(
            'Content-Type',
            'application/x-www-form-urlencoded'
        );
        
        String body =
            'code=' + EncodingUtil.urlEncode(code, 'UTF-8')
            + '&client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8')
            + '&client_secret=' + EncodingUtil.urlEncode(clientSecret, 'UTF-8')
            + '&redirect_uri=' + EncodingUtil.urlEncode(redirectUri, 'UTF-8')
            + '&grant_type=authorization_code';
        
        req.setBody(body);
        
        Http http = new Http();
        
        HttpResponse res = http.send(req);
        
        System.debug('TOKEN RESPONSE => ' + res.getBody());
        
        return res.getBody();
    }
    
    @AuraEnabled
    public static void saveConnection(
        String accessToken,
        String refreshToken
    ) {
        
        Google_Connection__c conn;
        
        List<Google_Connection__c> existingConnections = [
            SELECT Id
            FROM Google_Connection__c
            WHERE User__c = :UserInfo.getUserId()
            LIMIT 1
        ];
        
        if (!existingConnections.isEmpty()) {
            conn = existingConnections[0];
        } else {
            conn = new Google_Connection__c();
            conn.User__c = UserInfo.getUserId();
            conn.Name = UserInfo.getName();
        }
        
        conn.Access_Token__c = accessToken;
        conn.Refresh_Token__c = refreshToken;
        conn.Status__c = 'Connected';
        conn.Token_Expiry__c = System.now().addSeconds(3599);
        
        upsert conn;
    }
    
    private static String refreshCalendarToken(Google_Connection__c conn) {
        if (String.isBlank(conn.Refresh_Token__c) || conn.Refresh_Token__c.startsWith('mock_')) {
            return conn.Access_Token__c;
        }
        
        SyncForce_App_Setting__mdt calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleCalendar');
        if (calSetting == null) {
            calSetting = SyncForce_App_Setting__mdt.getInstance('GoogleDrive');
        }
        
        String clientId = calSetting.Client_ID__c;
        String clientSecret = calSetting.Client_Secret__c;
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://oauth2.googleapis.com/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        
        String body = 'client_id=' + EncodingUtil.urlEncode(clientId, 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode(clientSecret, 'UTF-8') +
                      '&refresh_token=' + EncodingUtil.urlEncode(conn.Refresh_Token__c, 'UTF-8') +
                      '&grant_type=refresh_token';
        req.setBody(body);
        
        Http h = new Http();
        HttpResponse res = h.send(req);
        
        if (res.getStatusCode() == 200) {
            Map<String, Object> responseData = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            String newAccessToken = (String) responseData.get('access_token');
            conn.Access_Token__c = newAccessToken;
            conn.Token_Expiry__c = System.now().addSeconds(3599);
            return newAccessToken;
        } else {
            System.debug('Google Calendar token refresh failed: Status=' + res.getStatusCode() + ' Body=' + res.getBody());
            return conn.Access_Token__c;
        }
    }
    
    private static String getMockCalendars() {
        return '{"items": [' +
               '{"id": "primary", "summary": "Primary Calendar", "primary": true, "backgroundColor": "#1a73e8"},' +
               '{"id": "cal_sales_101", "summary": "Sales & Pipeline Meetings", "backgroundColor": "#ecb22e"},' +
               '{"id": "cal_sprint_202", "summary": "Development Sprints", "backgroundColor": "#2eb67d"}' +
               ']}';
    }
    
    private static String getMockEvents() {
        String nowStr = System.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        String hourLaterStr = System.now().addHours(1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        String tomorrowStr = System.now().addDays(1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        String tomorrowLaterStr = System.now().addDays(1).addHours(1).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        
        return '{"items": [' +
               '{"id": "ev_1", "summary": "Salesforce Lead Kickoff meeting", "description": "Discuss SyncForce onboarding requirements.", "location": "Google Meet", "start": {"dateTime": "' + nowStr + '"}, "end": {"dateTime": "' + hourLaterStr + '"}},' +
               '{"id": "ev_2", "summary": "Weekly Pipeline Review", "description": "Review current opportunities in SF.", "location": "Conference Room A", "start": {"dateTime": "' + tomorrowStr + '"}, "end": {"dateTime": "' + tomorrowLaterStr + '"}},' +
               '{"id": "ev_3", "summary": "SyncForce Dashboard Sprint Planning", "description": "Design new calendar widget.", "location": "Google Meet", "start": {"dateTime": "' + System.now().addDays(2).formatGmt('yyyy-MM-dd\'T\'10:00:00\'Z\'') + '"}, "end": {"dateTime": "' + System.now().addDays(2).formatGmt('yyyy-MM-dd\'T\'11:30:00\'Z\'') + '"}}' +
               ']}';
    }
}