public with sharing class GoogleCalendarSyncHandler {
    
    public static void handleAfterInsert(List<Event> newEvents) {
        List<Id> eventIdsToSync = new List<Id>();
        for (Event ev : newEvents) {
            // Only sync if Google Event ID is blank (meaning created directly in SF)
            if (String.isBlank(ev.Google_Event_Id__c)) {
                eventIdsToSync.add(ev.Id);
            }
        }
        if (!eventIdsToSync.isEmpty()) {
            syncEventsToGoogle(eventIdsToSync);
        }
    }
    
    public static void handleAfterUpdate(List<Event> newEvents, Map<Id, Event> oldMap) {
        List<Id> eventIdsToUpdate = new List<Id>();
        for (Event ev : newEvents) {
            Event oldEv = oldMap.get(ev.Id);
            // Only update in Google if it has a Google Event ID AND any of the key fields changed
            if (String.isNotBlank(ev.Google_Event_Id__c) && 
                (ev.Subject != oldEv.Subject || 
                 ev.Description != oldEv.Description || 
                 ev.Location != oldEv.Location || 
                 ev.StartDateTime != oldEv.StartDateTime || 
                 ev.EndDateTime != oldEv.EndDateTime)) {
                eventIdsToUpdate.add(ev.Id);
            }
        }
        if (!eventIdsToUpdate.isEmpty()) {
            updateEventsInGoogle(eventIdsToUpdate);
        }
    }
    
    public static void handleAfterDelete(List<Event> oldEvents) {
        List<String> googleEventIdsToDelete = new List<String>();
        Id ownerId = null;
        for (Event ev : oldEvents) {
            if (String.isNotBlank(ev.Google_Event_Id__c)) {
                googleEventIdsToDelete.add(ev.Google_Event_Id__c);
                ownerId = ev.OwnerId;
            }
        }
        if (!googleEventIdsToDelete.isEmpty() && ownerId != null) {
            deleteEventsInGoogle(googleEventIdsToDelete, ownerId);
        }
    }
    
    @future(callout=true)
    public static void syncEventsToGoogle(List<Id> eventIds) {
        List<Event> events = [SELECT Id, Subject, Description, Location, StartDateTime, EndDateTime, OwnerId FROM Event WHERE Id IN :eventIds];
        List<Event> eventsToUpdate = new List<Event>();
        Google_Connection__c connToUpdate = null;
        
        for (Event ev : events) {
            Google_Connection__c conn = getConnectionForUser(ev.OwnerId);
            if (conn == null) continue;
            
            String googleEventId;
            if (conn.Access_Token__c != null && conn.Access_Token__c.startsWith('mock_')) {
                googleEventId = 'mock_ev_' + Integer.valueOf(Math.random() * 100000);
            } else {
                try {
                    String token = conn.Access_Token__c;
                    if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                        token = refreshCalendarToken(conn);
                        connToUpdate = conn;
                    }
                    
                    HttpRequest req = new HttpRequest();
                    req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/primary/events');
                    req.setMethod('POST');
                    req.setHeader('Authorization', 'Bearer ' + token);
                    req.setHeader('Content-Type', 'application/json');
                    
                    Map<String, Object> eventBody = new Map<String, Object>();
                    eventBody.put('summary', ev.Subject);
                    eventBody.put('description', ev.Description);
                    eventBody.put('location', ev.Location);
                    
                    String startIso = ev.StartDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                    String endIso = ev.EndDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                    
                    eventBody.put('start', new Map<String, String>{ 'dateTime' => startIso });
                    eventBody.put('end', new Map<String, String>{ 'dateTime' => endIso });
                    
                    req.setBody(JSON.serialize(eventBody));
                    
                    HttpResponse res = new Http().send(req);
                    if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                        Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                        googleEventId = (String) respMap.get('id');
                    } else if (res.getStatusCode() == 401) {
                        token = refreshCalendarToken(conn);
                        connToUpdate = conn;
                        req.setHeader('Authorization', 'Bearer ' + token);
                        res = new Http().send(req);
                        if (res.getStatusCode() == 200 || res.getStatusCode() == 201) {
                            Map<String, Object> respMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                            googleEventId = (String) respMap.get('id');
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error syncing event to Google: ' + e.getMessage());
                }
            }
            
            if (String.isNotBlank(googleEventId)) {
                eventsToUpdate.add(new Event(Id = ev.Id, Google_Event_Id__c = googleEventId));
            }
        }
        
        // DML operations AFTER all callouts
        if (connToUpdate != null) {
            update connToUpdate;
        }
        if (!eventsToUpdate.isEmpty()) {
            GoogleCalendarController.isTriggerDisabled = true;
            update eventsToUpdate;
            GoogleCalendarController.isTriggerDisabled = false;
        }
    }
    
    @future(callout=true)
    public static void updateEventsInGoogle(List<Id> eventIds) {
        List<Event> events = [SELECT Id, Subject, Description, Location, StartDateTime, EndDateTime, Google_Event_Id__c, OwnerId FROM Event WHERE Id IN :eventIds];
        Google_Connection__c connToUpdate = null;
        
        for (Event ev : events) {
            Google_Connection__c conn = getConnectionForUser(ev.OwnerId);
            if (conn == null || conn.Access_Token__c.startsWith('mock_')) continue;
            
            try {
                String token = conn.Access_Token__c;
                if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                    token = refreshCalendarToken(conn);
                    connToUpdate = conn;
                }
                
                HttpRequest req = new HttpRequest();
                String evIdEsc = EncodingUtil.urlEncode(ev.Google_Event_Id__c, 'UTF-8');
                req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/primary/events/' + evIdEsc);
                req.setMethod('PUT');
                req.setHeader('Authorization', 'Bearer ' + token);
                req.setHeader('Content-Type', 'application/json');
                
                Map<String, Object> eventBody = new Map<String, Object>();
                eventBody.put('summary', ev.Subject);
                eventBody.put('description', ev.Description);
                eventBody.put('location', ev.Location);
                
                String startIso = ev.StartDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                String endIso = ev.EndDateTime.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
                
                eventBody.put('start', new Map<String, String>{ 'dateTime' => startIso });
                eventBody.put('end', new Map<String, String>{ 'dateTime' => endIso });
                
                req.setBody(JSON.serialize(eventBody));
                
                HttpResponse res = new Http().send(req);
                if (res.getStatusCode() == 401) {
                    token = refreshCalendarToken(conn);
                    connToUpdate = conn;
                    req.setHeader('Authorization', 'Bearer ' + token);
                    res = new Http().send(req);
                }
                
                if (res.getStatusCode() == 404) {
                    List<String> otherCalendars = GoogleCalendarController.getCalendarIdsFromList(token);
                    for (String otherCal : otherCalendars) {
                        if (otherCal != 'primary') {
                            req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/' + EncodingUtil.urlEncode(otherCal, 'UTF-8') + '/events/' + evIdEsc);
                            res = new Http().send(req);
                            if (res.getStatusCode() == 200 || res.getStatusCode() == 204) {
                                break;
                            }
                        }
                    }
                }
            } catch (Exception e) {
                System.debug('Error updating event in Google: ' + e.getMessage());
            }
        }
        
        if (connToUpdate != null) {
            update connToUpdate;
        }
    }
    
    @future(callout=true)
    public static void deleteEventsInGoogle(List<String> googleEventIds, Id ownerId) {
        Google_Connection__c conn = getConnectionForUser(ownerId);
        if (conn == null || conn.Access_Token__c.startsWith('mock_')) return;
        Google_Connection__c connToUpdate = null;
        
        for (String googleEventId : googleEventIds) {
            try {
                String token = conn.Access_Token__c;
                if (conn.Token_Expiry__c != null && conn.Token_Expiry__c < System.now()) {
                    token = refreshCalendarToken(conn);
                    connToUpdate = conn;
                }
                
                HttpRequest req = new HttpRequest();
                String evIdEsc = EncodingUtil.urlEncode(googleEventId, 'UTF-8');
                req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/primary/events/' + evIdEsc);
                req.setMethod('DELETE');
                req.setHeader('Authorization', 'Bearer ' + token);
                
                HttpResponse res = new Http().send(req);
                if (res.getStatusCode() == 401) {
                    token = refreshCalendarToken(conn);
                    connToUpdate = conn;
                    req.setHeader('Authorization', 'Bearer ' + token);
                    res = new Http().send(req);
                }
                
                if (res.getStatusCode() == 404) {
                    List<String> otherCalendars = GoogleCalendarController.getCalendarIdsFromList(token);
                    for (String otherCal : otherCalendars) {
                        if (otherCal != 'primary') {
                            req.setEndpoint('https://www.googleapis.com/calendar/v3/calendars/' + EncodingUtil.urlEncode(otherCal, 'UTF-8') + '/events/' + evIdEsc);
                            res = new Http().send(req);
                            if (res.getStatusCode() == 200 || res.getStatusCode() == 204) {
                                break;
                            }
                        }
                    }
                }
            } catch (Exception e) {
                System.debug('Error deleting event in Google: ' + e.getMessage());
            }
        }
        
        if (connToUpdate != null) {
            update connToUpdate;
        }
    }
    
    private static Google_Connection__c getConnectionForUser(Id userId) {
        List<Google_Connection__c> existingConnections = [
            SELECT Id, Name, Status__c, Google_Email__c, Access_Token__c, Refresh_Token__c, Token_Expiry__c
            FROM Google_Connection__c
            WHERE User__c = :userId
            LIMIT 1
        ];
        if (!existingConnections.isEmpty()) {
            return existingConnections[0];
        }
        return null;
    }
    
    private static String refreshCalendarToken(Google_Connection__c conn) {
        if (String.isBlank(conn.Refresh_Token__c) || conn.Refresh_Token__c.startsWith('mock_')) {
            return conn.Access_Token__c;
        }
        
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://oauth2.googleapis.com/token');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        
        String body = 'client_id=' + EncodingUtil.urlEncode('682457307545-6sbqt153j1nikrgng5m24r2s200l8mjj.apps.googleusercontent.com', 'UTF-8') +
                      '&client_secret=' + EncodingUtil.urlEncode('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', 'UTF-8') +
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
            return conn.Access_Token__c;
        }
    }
}