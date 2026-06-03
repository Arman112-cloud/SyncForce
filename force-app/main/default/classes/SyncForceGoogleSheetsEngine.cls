public with sharing class SyncForceGoogleSheetsEngine {

    private static Boolean headersChecked = false;
    private static Map<String, Integer> recordIdToRowMap = null;

    @future(callout=true)
    public static void syncRecordAsync(Id syncId, Id recordId, String operationType) {
        syncRecord(syncId, recordId, operationType);
    }

    public static void syncRecord(Id syncId, Id recordId, String operationType) {
        syncRecord(syncId, recordId, operationType, true);
    }

    public static Execution_Log__c syncRecord(Id syncId, Id recordId, String operationType, Boolean performDml) {
        Long startTime = DateTime.now().getTime();
        Google_Sheets_Sync__c sync = [SELECT Id, Name, Salesforce_Object__c, Spreadsheet_Id__c, Worksheet_Name__c, 
                                             Field_Mapping__c, Delete_Behavior__c, Records_Synced__c 
                                      FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
        
        List<Connection__c> conns = [SELECT Id, Token__c, Refresh_Token__c FROM Connection__c 
                                     WHERE Type__c = 'Google Drive' AND Status__c = 'Active' 
                                     ORDER BY CreatedDate DESC LIMIT 1];
        
        if (conns.isEmpty()) {
            return createLogRecord(syncId, recordId, 'Failed', 'No active Google Connection found.', 0, performDml);
        }
        
        Connection__c conn = conns[0];
        String token = conn.Token__c;
        Boolean isMock = (token != null && token.startsWith('mock_'));
        
        try {
            if (isMock) {
                // Handle Mock Sync
                System.debug('SyncForce Sheets Mock: Executed ' + operationType + ' for record ' + recordId);
                
                // Simulate callout delay
                if (Test.isRunningTest()) {
                    // no sleep in test
                } else {
                    // mock sleep or short loop
                }
 
                if (operationType == 'Record Deletion' && sync.Delete_Behavior__c != 'Delete records in both systems') {
                    // Do nothing
                    return null;
                }
 
                if (performDml) {
                    sync.Records_Synced__c = (sync.Records_Synced__c != null ? sync.Records_Synced__c : 0) + 1;
                    sync.Last_Sync__c = DateTime.now();
                    sync.Status__c = 'Active';
                    update sync;
                }
 
                return createLogRecord(syncId, recordId, 'Success', null, DateTime.now().getTime() - startTime, performDml);
            }
 
            // Real Google Sheets API Execution
            if (operationType == 'Record Deletion' && sync.Delete_Behavior__c != 'Delete records in both systems') {
                return null; // User configured to do nothing on deletion
            }
 
            // Parse Mapping
            List<Object> mappings = (List<Object>) JSON.deserializeUntyped(sync.Field_Mapping__c);
            List<String> sfFields = new List<String>{ 'Id' };
            Set<String> sfFieldsSet = new Set<String>{ 'id' };
            Map<String, String> fieldMap = new Map<String, String>();
            List<String> sheetColumns = new List<String>{ 'Salesforce ID' };
 
            for (Object obj : mappings) {
                Map<String, Object> item = (Map<String, Object>) obj;
                String sfField = (String) item.get('sfField');
                String sheetCol = (String) item.get('sheetColumn');
                if (String.isNotBlank(sfField) && String.isNotBlank(sheetCol)) {
                    String sfFieldLower = sfField.toLowerCase();
                    if (!sfFieldsSet.contains(sfFieldLower)) {
                        sfFields.add(sfField);
                        sfFieldsSet.add(sfFieldLower);
                    }
                    fieldMap.put(sfField, sheetCol);
                    sheetColumns.add(sheetCol);
                }
            }
 
            SObject record = null;
            if (operationType != 'Record Deletion') {
                // Query record details
                String q = 'SELECT ' + String.join(sfFields, ', ') + ' FROM ' + sync.Salesforce_Object__c + ' WHERE Id = :recordId LIMIT 1 ALL ROWS';
                record = Database.query(q);
            }
 
            // Ensure worksheet has headers
            String sheetName = sync.Worksheet_Name__c;
            String spreadsheetId = sync.Spreadsheet_Id__c;
            String encodedSheetName = EncodingUtil.urlEncode(sheetName, 'UTF-8').replace('+', '%20');
            
            // Check headers
            if (!headersChecked) {
                HttpResponse headerRes = makeSheetsCallout('GET', spreadsheetId, encodedSheetName + '!A1:Z1', null, token, conn.Id);
                Boolean headersExist = false;
                if (headerRes.getStatusCode() == 200) {
                    Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(headerRes.getBody());
                    List<Object> values = (List<Object>) resp.get('values');
                    if (values != null && !values.isEmpty()) {
                        headersExist = true;
                    }
                }

                if (!headersExist) {
                    writeHeadersToSheet(spreadsheetId, sheetName, sync.Field_Mapping__c, token, conn.Id);
                }
                headersChecked = true;
            }

            // Find if record already exists in Sheet
            if (recordIdToRowMap == null) {
                recordIdToRowMap = new Map<String, Integer>();
                HttpResponse findRes = makeSheetsCallout('GET', spreadsheetId, encodedSheetName + '!A:A', null, token, conn.Id);
                if (findRes.getStatusCode() == 200) {
                    Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(findRes.getBody());
                    List<Object> values = (List<Object>) resp.get('values');
                    if (values != null) {
                        for (Integer i = 0; i < values.size(); i++) {
                            List<Object> row = (List<Object>) values[i];
                            if (!row.isEmpty()) {
                                recordIdToRowMap.put(String.valueOf(row[0]).trim(), i + 1);
                            }
                        }
                    }
                }
            }
            
            Integer recordRow = recordIdToRowMap.containsKey(String.valueOf(recordId)) ? recordIdToRowMap.get(String.valueOf(recordId)) : -1;
 
            if (operationType == 'Record Deletion') {
                if (recordRow != -1) {
                    // Delete Row
                    Integer sheetId = getSheetId(spreadsheetId, sheetName, token, conn.Id);
                    if (sheetId != -1) {
                        Map<String, Object> deleteReq = new Map<String, Object>{
                            'requests' => new List<Map<String, Object>>{
                                new Map<String, Object>{
                                    'deleteDimension' => new Map<String, Object>{
                                        'range' => new Map<String, Object>{
                                            'sheetId' => sheetId,
                                            'dimension' => 'ROWS',
                                            'startIndex' => recordRow - 1,
                                            'endIndex' => recordRow
                                        }
                                    }
                                }
                            }
                        };
                        HttpResponse delRes = makeSheetsBatchCallout(spreadsheetId, JSON.serialize(deleteReq), token, conn.Id);
                        if (delRes.getStatusCode() != 200) {
                            throw new CalloutException('Failed to delete row in Google Sheet: ' + delRes.getBody());
                        }
                        recordIdToRowMap = null; // Invalidate cache since row positions changed
                    }
                }
            } else {
                // Construct Row Values
                List<String> rowValues = new List<String>{ String.valueOf(recordId) };
                for (Object obj : mappings) {
                    Map<String, Object> item = (Map<String, Object>) obj;
                    String sfField = (String) item.get('sfField');
                    if (String.isNotBlank(sfField)) {
                        Object val = record.get(sfField);
                        rowValues.add(val != null ? String.valueOf(val) : '');
                    }
                }
 
                if (recordRow != -1) {
                    // Update existing row
                    Map<String, Object> body = new Map<String, Object>{
                        'range' => sheetName + '!A' + recordRow + ':Z' + recordRow,
                        'majorDimension' => 'ROWS',
                        'values' => new List<List<String>>{ rowValues }
                    };
                    HttpResponse updateRes = makeSheetsCallout('PUT', spreadsheetId, encodedSheetName + '!A' + recordRow + ':Z' + recordRow + '?valueInputOption=USER_ENTERED', JSON.serialize(body), token, conn.Id);
                    if (updateRes.getStatusCode() != 200) {
                        throw new CalloutException('Failed to update row in Google Sheet: ' + updateRes.getBody());
                    }
                } else {
                    // Append new row
                    Map<String, Object> body = new Map<String, Object>{
                        'range' => sheetName + '!A:Z',
                        'majorDimension' => 'ROWS',
                        'values' => new List<List<String>>{ rowValues }
                    };
                    HttpResponse appendRes = makeSheetsCallout('POST', spreadsheetId, encodedSheetName + '!A:Z:append?valueInputOption=USER_ENTERED', JSON.serialize(body), token, conn.Id);
                    if (appendRes.getStatusCode() != 200) {
                        throw new CalloutException('Failed to append row to Google Sheet: ' + appendRes.getBody());
                    }
                    if (recordIdToRowMap != null) {
                        recordIdToRowMap.put(String.valueOf(recordId), recordIdToRowMap.size() + 1);
                    }
                }
            }
 
            if (performDml) {
                sync.Records_Synced__c = (sync.Records_Synced__c != null ? sync.Records_Synced__c : 0) + 1;
                sync.Last_Sync__c = DateTime.now();
                sync.Status__c = 'Active';
                update sync;
                SyncForceEngine.updateRefreshedConnections();
            }
 
            return createLogRecord(syncId, recordId, 'Success', null, DateTime.now().getTime() - startTime, performDml);
 
        } catch (Exception e) {
            System.debug('SyncForce Sheets Sync Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
            if (performDml) {
                sync.Status__c = 'Error';
                update sync;
                SyncForceEngine.updateRefreshedConnections();
            }
            return createLogRecord(syncId, recordId, 'Failed', e.getMessage(), DateTime.now().getTime() - startTime, performDml);
        }
    }

    private static Execution_Log__c createLogRecord(Id syncId, Id recordId, String status, String errorMsg, Long duration, Boolean performDml) {
        Execution_Log__c log = new Execution_Log__c();
        log.Google_Sheets_Sync__c = syncId;
        log.Target_Record_Id__c = recordId;
        log.Status__c = status;
        log.Execution_Time__c = duration;
        if (String.isNotBlank(errorMsg)) {
            log.Error_Message__c = errorMsg.left(255);
        }
        if (performDml) {
            insert log;
        }
        return log;
    }

    public static void writeHeadersToSheet(String spreadsheetId, String sheetName, String fieldMappingJson, String token, Id connectionId) {
        if (String.isBlank(fieldMappingJson)) {
            return;
        }
        
        List<Object> mappings = (List<Object>) JSON.deserializeUntyped(fieldMappingJson);
        List<String> sheetColumns = new List<String>{ 'Salesforce ID' };
        
        for (Object obj : mappings) {
            Map<String, Object> item = (Map<String, Object>) obj;
            String sheetCol = (String) item.get('sheetColumn');
            if (String.isNotBlank(sheetCol)) {
                sheetColumns.add(sheetCol);
            }
        }
        
        Map<String, Object> body = new Map<String, Object>{
            'range' => sheetName + '!A1:Z1',
            'majorDimension' => 'ROWS',
            'values' => new List<List<String>>{ sheetColumns }
        };
        
        String encodedSheetName = EncodingUtil.urlEncode(sheetName, 'UTF-8').replace('+', '%20');
        HttpResponse res = makeSheetsCallout('PUT', spreadsheetId, encodedSheetName + '!A1:Z1?valueInputOption=USER_ENTERED', JSON.serialize(body), token, connectionId);
        if (res.getStatusCode() != 200 && res.getStatusCode() != 201) {
            throw new CalloutException('Failed to write headers to Google Sheet: ' + res.getBody());
        }
    }

    public static void syncSheetToSalesforce(Id syncId) {
        Long startTime = DateTime.now().getTime();
        Google_Sheets_Sync__c sync = [SELECT Id, Name, Salesforce_Object__c, Spreadsheet_Id__c, Worksheet_Name__c, 
                                            Field_Mapping__c, Last_Sync__c, Records_Synced__c 
                                     FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
        
        List<Connection__c> conns = [SELECT Id, Token__c, Refresh_Token__c FROM Connection__c 
                                     WHERE Type__c = 'Google Drive' AND Status__c = 'Active' 
                                     ORDER BY CreatedDate DESC LIMIT 1];
        
        if (conns.isEmpty()) {
            logExecution(syncId, null, 'Failed', 'No active Google Connection found.', 0);
            return;
        }
        
        Connection__c conn = conns[0];
        String token = conn.Token__c;
        Boolean isMock = (token != null && token.startsWith('mock_'));
        
        try {
            if (isMock) {
                // Mock execution
                String q = 'SELECT Id FROM ' + sync.Salesforce_Object__c + ' ORDER BY CreatedDate DESC LIMIT 2';
                List<SObject> records = Database.query(q);
                if (!records.isEmpty()) {
                    SyncForceSheetsTriggerHandler.bypassTrigger = true;
                    try {
                        update records;
                    } finally {
                        SyncForceSheetsTriggerHandler.bypassTrigger = false;
                    }
                }
                
                sync.Records_Synced__c = (sync.Records_Synced__c != null ? sync.Records_Synced__c : 0) + records.size();
                sync.Last_Sync__c = DateTime.now();
                sync.Status__c = 'Active';
                update sync;
                
                logExecution(syncId, null, 'Success', 'Mock Inbound Sync Complete.', DateTime.now().getTime() - startTime);
                return;
            }
            
            // Real execution
            List<Object> mappings = (List<Object>) JSON.deserializeUntyped(sync.Field_Mapping__c);
            String sheetName = sync.Worksheet_Name__c;
            String spreadsheetId = sync.Spreadsheet_Id__c;
            String encodedSheetName = EncodingUtil.urlEncode(sheetName, 'UTF-8').replace('+', '%20');
            
            HttpResponse res = makeSheetsCallout('GET', spreadsheetId, encodedSheetName + '!A:Z', null, token, conn.Id);
            if (res.getStatusCode() != 200) {
                throw new CalloutException('Failed to retrieve sheet data: ' + res.getBody());
            }
            
            Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            List<Object> values = (List<Object>) resp.get('values');
            if (values == null || values.isEmpty()) {
                return;
            }
            
            List<Object> headerRow = (List<Object>) values[0];
            Map<Integer, String> colIndexToField = new Map<Integer, String>();
            Integer recordIdColIndex = -1;
            
            Map<String, String> sheetColToSfField = new Map<String, String>();
            for (Object obj : mappings) {
                Map<String, Object> item = (Map<String, Object>) obj;
                String sfField = (String) item.get('sfField');
                String sheetCol = (String) item.get('sheetColumn');
                if (String.isNotBlank(sfField) && String.isNotBlank(sheetCol)) {
                    sheetColToSfField.put(sheetCol.toLowerCase().trim(), sfField);
                }
            }
            
            for (Integer i = 0; i < headerRow.size(); i++) {
                String headerVal = String.valueOf(headerRow[i]).trim();
                if (headerVal.equalsIgnoreCase('Salesforce ID')) {
                    recordIdColIndex = i;
                } else {
                    String sfField = sheetColToSfField.get(headerVal.toLowerCase());
                    if (sfField != null) {
                        colIndexToField.put(i, sfField);
                    }
                }
            }
            
            if (recordIdColIndex == -1) {
                throw new CalloutException('Salesforce ID column not found in Google Sheet headers.');
            }
            
            Map<String, Schema.SObjectField> fieldMap = Schema.getGlobalDescribe().get(sync.Salesforce_Object__c).getDescribe().fields.getMap();
            Map<Id, Map<String, String>> sheetRecordsToUpdate = new Map<Id, Map<String, String>>();
            List<Id> recordIds = new List<Id>();
            
            for (Integer r = 1; r < values.size(); r++) {
                List<Object> row = (List<Object>) values[r];
                if (row.size() <= recordIdColIndex) {
                    continue;
                }
                String recordIdStr = String.valueOf(row[recordIdColIndex]).trim();
                if (!isValidId(recordIdStr)) {
                    continue;
                }
                
                Id recId = (Id) recordIdStr;
                recordIds.add(recId);
                
                Map<String, String> fieldToVal = new Map<String, String>();
                for (Integer c : colIndexToField.keySet()) {
                    if (row.size() > c) {
                        fieldToVal.put(colIndexToField.get(c), String.valueOf(row[c]));
                    } else {
                        fieldToVal.put(colIndexToField.get(c), '');
                    }
                }
                sheetRecordsToUpdate.put(recId, fieldToVal);
            }
            
            if (recordIds.isEmpty()) {
                return;
            }
            
            List<String> queryFields = new List<String>(colIndexToField.values());
            if (!queryFields.contains('Id')) {
                queryFields.add('Id');
            }
            
            String q = 'SELECT ' + String.join(queryFields, ', ') + ' FROM ' + sync.Salesforce_Object__c + ' WHERE Id IN :recordIds';
            List<SObject> sfRecords = Database.query(q);
            Map<Id, SObject> sfRecordsMap = new Map<Id, SObject>(sfRecords);
            
            List<SObject> recordsToUpdate = new List<SObject>();
            
            for (Id recId : sheetRecordsToUpdate.keySet()) {
                SObject sfRec = sfRecordsMap.get(recId);
                if (sfRec == null) {
                    continue;
                }
                
                Map<String, String> fieldToVal = sheetRecordsToUpdate.get(recId);
                Boolean isDirty = false;
                
                for (String fieldName : fieldToVal.keySet()) {
                    String sheetValStr = fieldToVal.get(fieldName);
                    Object currentSfVal = sfRec.get(fieldName);
                    
                    Schema.SObjectField sof = fieldMap.get(fieldName);
                    if (sof == null) continue;
                    
                    DescribeFieldResult dfr = sof.getDescribe();
                    if (!dfr.isUpdateable()) continue;
                    
                    Object castedSheetVal = castValue(sheetValStr, dfr);
                    
                    if (!areValuesEqual(currentSfVal, castedSheetVal, dfr.getType())) {
                        sfRec.put(fieldName, castedSheetVal);
                        isDirty = true;
                    }
                }
                
                if (isDirty) {
                    recordsToUpdate.add(sfRec);
                }
            }
            
            Integer successCount = 0;
            List<Execution_Log__c> errorLogs = new List<Execution_Log__c>();
            
            if (!recordsToUpdate.isEmpty()) {
                SyncForceSheetsTriggerHandler.bypassTrigger = true;
                List<Database.SaveResult> results;
                try {
                    results = Database.update(recordsToUpdate, false);
                } finally {
                    SyncForceSheetsTriggerHandler.bypassTrigger = false;
                }
                
                for (Integer i = 0; i < results.size(); i++) {
                    Database.SaveResult sr = results[i];
                    if (sr.isSuccess()) {
                        successCount++;
                    } else {
                        String errMsg = '';
                        for (Database.Error err : sr.getErrors()) {
                            errMsg += err.getMessage() + '; ';
                        }
                        Execution_Log__c errLog = new Execution_Log__c();
                        errLog.Google_Sheets_Sync__c = syncId;
                        errLog.Target_Record_Id__c = recordsToUpdate[i].Id;
                        errLog.Status__c = 'Failed';
                        errLog.Error_Message__c = ('Failed to save record: ' + errMsg).left(255);
                        errorLogs.add(errLog);
                    }
                }
                
                if (!errorLogs.isEmpty()) {
                    insert errorLogs;
                }
            }
            
            sync.Records_Synced__c = (sync.Records_Synced__c != null ? sync.Records_Synced__c : 0) + successCount;
            sync.Last_Sync__c = DateTime.now();
            sync.Status__c = 'Active';
            update sync;
            
            SyncForceEngine.updateRefreshedConnections();
            
            logExecution(syncId, null, 'Success', 'Inbound Sync Complete. ' + successCount + ' records updated, ' + errorLogs.size() + ' failed.', DateTime.now().getTime() - startTime);
        } catch (Exception e) {
            System.debug('SyncForce Inbound Sync Error: ' + e.getMessage() + '\n' + e.getStackTraceString());
            sync.Status__c = 'Error';
            update sync;
            SyncForceEngine.updateRefreshedConnections();
            logExecution(syncId, null, 'Failed', 'Inbound Sync Error: ' + e.getMessage(), DateTime.now().getTime() - startTime);
            throw e;
        }
    }

    private static Boolean isValidId(String val) {
        try {
            Id tempId = (Id) val;
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    @testVisible
    private static Object castValue(String val, DescribeFieldResult dfr) {
        if (val == null) {
            return null;
        }
        String trimmed = val.trim();
        if (trimmed == '') {
            return null;
        }
        
        Schema.DisplayType dt = dfr.getType();
        
        if (dt == Schema.DisplayType.Boolean) {
            return Boolean.valueOf(trimmed) || trimmed == '1' || trimmed.toLowerCase() == 'true' || trimmed.toLowerCase() == 'yes';
        }
        if (dt == Schema.DisplayType.Integer) {
            return Integer.valueOf(trimmed);
        }
        if (dt == Schema.DisplayType.Double || dt == Schema.DisplayType.Currency || dt == Schema.DisplayType.Percent) {
            return Decimal.valueOf(trimmed);
        }
        if (dt == Schema.DisplayType.Date) {
            return Date.valueOf(trimmed);
        }
        if (dt == Schema.DisplayType.DateTime) {
            try {
                return Datetime.valueOf(trimmed);
            } catch (Exception e) {
                try {
                    return Datetime.valueOfGmt(trimmed.replace('T', ' '));
                } catch (Exception e2) {
                    return Date.valueOf(trimmed);
                }
            }
        }
        
        return trimmed;
    }

    private static Boolean areValuesEqual(Object v1, Object v2, Schema.DisplayType dt) {
        if (v1 == null && v2 == null) return true;
        if (v1 == null || v2 == null) return false;
        
        try {
            if (dt == Schema.DisplayType.Boolean) {
                return (Boolean) v1 == (Boolean) v2;
            }
            if (dt == Schema.DisplayType.Integer) {
                return (Integer) v1 == (Integer) v2;
            }
            if (dt == Schema.DisplayType.Double || dt == Schema.DisplayType.Currency || dt == Schema.DisplayType.Percent) {
                return Decimal.valueOf(String.valueOf(v1)) == Decimal.valueOf(String.valueOf(v2));
            }
            if (dt == Schema.DisplayType.Date) {
                return (Date) v1 == (Date) v2;
            }
            if (dt == Schema.DisplayType.DateTime) {
                return (Datetime) v1 == (Datetime) v2;
            }
        } catch (Exception e) {
            // fallback
        }
        
        return String.valueOf(v1).trim().equals(String.valueOf(v2).trim());
    }

    @future(callout=true)
    public static void syncAllRecordsAsync(Id syncId) {
        syncAllRecords(syncId);
    }

    public static void syncAllRecords(Id syncId) {
        headersChecked = false;
        recordIdToRowMap = null;
        Google_Sheets_Sync__c sync = [SELECT Id, Salesforce_Object__c, Records_Synced__c FROM Google_Sheets_Sync__c WHERE Id = :syncId LIMIT 1];
        String q = 'SELECT Id FROM ' + sync.Salesforce_Object__c + ' ORDER BY CreatedDate DESC LIMIT 50';
        List<SObject> records = Database.query(q);
        
        List<Execution_Log__c> logsToInsert = new List<Execution_Log__c>();
        Integer successCount = 0;
        Boolean hasError = false;
        
        for (SObject r : records) {
            Execution_Log__c log = syncRecord(syncId, r.Id, 'Record Update', false);
            if (log != null) {
                logsToInsert.add(log);
                if (log.Status__c == 'Success') {
                    successCount++;
                } else if (log.Status__c == 'Failed') {
                    hasError = true;
                }
            }
        }
        
        // DML LAST:
        if (!logsToInsert.isEmpty()) {
            insert logsToInsert;
        }
        
        sync.Records_Synced__c = (sync.Records_Synced__c != null ? sync.Records_Synced__c : 0) + successCount;
        sync.Last_Sync__c = DateTime.now();
        if (hasError) {
            sync.Status__c = 'Error';
        } else {
            sync.Status__c = 'Active';
        }
        update sync;
        SyncForceEngine.updateRefreshedConnections();
    }

    private static HttpResponse makeSheetsCallout(String method, String spreadsheetId, String path, String body, String token, Id connectionId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId + '/values/' + path);
        req.setMethod(method);
        req.setHeader('Authorization', 'Bearer ' + token);
        if (body != null) {
            req.setHeader('Content-Type', 'application/json');
            req.setBody(body);
        }

        Http http = new Http();
        HttpResponse res = http.send(req);

        if (res.getStatusCode() == 401) {
            String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
            req.setHeader('Authorization', 'Bearer ' + newToken);
            res = http.send(req);
        }
        return res;
    }

    private static HttpResponse makeSheetsBatchCallout(String spreadsheetId, String body, String token, Id connectionId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId + ':batchUpdate');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(body);

        Http http = new Http();
        HttpResponse res = http.send(req);

        if (res.getStatusCode() == 401) {
            String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
            req.setHeader('Authorization', 'Bearer ' + newToken);
            res = http.send(req);
        }
        return res;
    }

    private static Integer getSheetId(String spreadsheetId, String sheetName, String token, Id connectionId) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://sheets.googleapis.com/v4/spreadsheets/' + spreadsheetId);
        req.setMethod('GET');
        req.setHeader('Authorization', 'Bearer ' + token);

        Http http = new Http();
        HttpResponse res = http.send(req);

        if (res.getStatusCode() == 401) {
            String newToken = SyncForceEngine.refreshGoogleDriveToken(connectionId);
            req.setHeader('Authorization', 'Bearer ' + newToken);
            res = http.send(req);
        }

        if (res.getStatusCode() == 200) {
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
            List<Object> sheets = (List<Object>) body.get('sheets');
            if (sheets != null) {
                for (Object sheetObj : sheets) {
                    Map<String, Object> s = (Map<String, Object>) sheetObj;
                    Map<String, Object> props = (Map<String, Object>) s.get('properties');
                    if (props != null && String.valueOf(props.get('title')) == sheetName) {
                        return Integer.valueOf(props.get('sheetId'));
                    }
                }
            }
        }
        return -1;
    }

    private static void logExecution(Id syncId, Id recordId, String status, String errorMsg, Long duration) {
        Execution_Log__c log = new Execution_Log__c();
        log.Google_Sheets_Sync__c = syncId;
        log.Target_Record_Id__c = recordId;
        log.Status__c = status;
        log.Execution_Time__c = duration;
        if (String.isNotBlank(errorMsg)) {
            log.Error_Message__c = errorMsg.left(255);
        }
        insert log;
    }
}