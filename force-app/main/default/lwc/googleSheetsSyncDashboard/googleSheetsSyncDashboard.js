import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getGoogleConnection from '@salesforce/apex/SyncForceGoogleSheetsController.getGoogleConnection';
import getGoogleAuthUrl from '@salesforce/apex/SyncForceGoogleSheetsController.getGoogleAuthUrl';
import disconnectGoogle from '@salesforce/apex/SyncForceGoogleSheetsController.disconnectGoogle';
import getSalesforceObjects from '@salesforce/apex/SyncForceGoogleSheetsController.getSalesforceObjects';
import getObjectFields from '@salesforce/apex/SyncForceGoogleSheetsController.getObjectFields';
import getSyncConfigs from '@salesforce/apex/SyncForceGoogleSheetsController.getSyncConfigs';
import saveSyncConfig from '@salesforce/apex/SyncForceGoogleSheetsController.saveSyncConfig';
import deleteSyncConfig from '@salesforce/apex/SyncForceGoogleSheetsController.deleteSyncConfig';
import toggleSyncStatus from '@salesforce/apex/SyncForceGoogleSheetsController.toggleSyncStatus';
import getGoogleSpreadsheets from '@salesforce/apex/SyncForceGoogleSheetsController.getGoogleSpreadsheets';
import getGoogleWorksheets from '@salesforce/apex/SyncForceGoogleSheetsController.getGoogleWorksheets';
import getSyncStats from '@salesforce/apex/SyncForceGoogleSheetsController.getSyncStats';
import triggerManualSync from '@salesforce/apex/SyncForceGoogleSheetsController.triggerManualSync';
import getSyncLogs from '@salesforce/apex/SyncForceGoogleSheetsController.getSyncLogs';
import createMockConnection from '@salesforce/apex/SyncForceController.createMockConnection';

export default class GoogleSheetsSyncDashboard extends LightningElement {
    @track activeMenu = 'Dashboard';
    @track isLoading = false;
    
    // Auth & Connection
    @track connection = null;
    
    // Stats
    @track stats = {
        connectedEmail: 'Not Connected',
        connectionStatus: 'Disconnected',
        activeSyncs: 0,
        recordsSynced: 0,
        failedSyncs: 0,
        lastSyncTime: 'Never'
    };

    // Lists
    @track syncConfigs = [];
    @track searchObjQuery = '';
    @track allObjects = [];
    @track filteredObjects = [];
    @track objectFields = [];
    @track spreadsheets = [];
    @track worksheets = [];
    @track logs = [];

    // Setup Wizard State
    @track wizardStep = 1;
    @track wizardActive = false;
    @track selectedSyncId = null;

    // Wizard Form Data
    @track syncName = '';
    @track selectedObject = '';
    @track sheetOption = 'create'; // 'create' or 'select'
    @track spreadsheetId = '';
    @track spreadsheetName = '';
    @track worksheetName = '';
    @track description = '';
    @track fieldMappings = [];
    @track syncDirection = 'Salesforce -> Sheet';
    @track syncFrequency = 'Real-time (Triggers + Webhooks)';
    @track conflictResolution = 'Salesforce Wins';
    @track deleteBehavior = 'Delete records in both systems';
    @track retryAttempts = 3;
    @track retryInterval = '5 Minutes';

    // UI helpers
    @track wizardActivated = false;

    // Sidebar options
    sidebarMenu = [
        { label: 'Dashboard', value: 'Dashboard', icon: 'utility:home' },
        { label: 'Connected Objects', value: 'Connected Objects', icon: 'utility:table' },
        { label: 'Create New Sync', value: 'Create New Sync', icon: 'utility:add' },
        { label: 'Sync Activity', value: 'Sync Activity', icon: 'utility:activity' },
        { label: 'Failed Records', value: 'Failed Records', icon: 'utility:warning' },
        { label: 'Jobs & Batches', value: 'Jobs & Batches', icon: 'utility:apex' },
        { label: 'Google Connection', value: 'Google Connection', icon: 'utility:world' },
        { label: 'Google Calendar', value: 'Google Calendar', icon: 'utility:calendar' },
        { label: 'Settings', value: 'Settings', icon: 'utility:settings' },
        { label: 'Users & Permissions', value: 'Users & Permissions', icon: 'utility:people' },
        { label: 'Logs', value: 'Logs', icon: 'utility:outward_bound' }
    ];

    get menuDashboard() { return this.activeMenu === 'Dashboard'; }
    get menuConnectedObjects() { return this.activeMenu === 'Connected Objects' || this.activeMenu === 'Dashboard'; }
    get menuCreateNewSync() { return this.activeMenu === 'Create New Sync'; }
    get menuSyncActivity() { return this.activeMenu === 'Sync Activity'; }
    get menuFailedRecords() { return this.activeMenu === 'Failed Records'; }
    get menuJobsBatches() { return this.activeMenu === 'Jobs & Batches'; }
    get menuGoogleConnection() { return this.activeMenu === 'Google Connection'; }
    get menuGoogleCalendar() { return this.activeMenu === 'Google Calendar'; }
    get menuSettings() { return this.activeMenu === 'Settings'; }
    get menuUsersPermissions() { return this.activeMenu === 'Users & Permissions'; }
    get menuLogs() { return this.activeMenu === 'Logs'; }

    // Wizard Step flags
    get step1() { return this.wizardStep === 1; }
    get step2() { return this.wizardStep === 2; }
    get step3() { return this.wizardStep === 3; }
    get step4() { return this.wizardStep === 4; }
    get step5() { return this.wizardStep === 5; }
    get step6() { return this.wizardStep === 6; }

    get stepClass1() { return this.wizardStep >= 1 ? 'step-item active' : 'step-item'; }
    get stepClass2() { return this.wizardStep >= 2 ? 'step-item active' : 'step-item'; }
    get stepClass3() { return this.wizardStep >= 3 ? 'step-item active' : 'step-item'; }
    get stepClass4() { return this.wizardStep >= 4 ? 'step-item active' : 'step-item'; }
    get stepClass5() { return this.wizardStep >= 5 ? 'step-item active' : 'step-item'; }
    get stepClass6() { return this.wizardStep >= 6 ? 'step-item active' : 'step-item'; }

    get isGoogleConnected() {
        return this.connection && this.connection.Status__c === 'Active';
    }

    get isNextStep1Disabled() {
        return !this.isGoogleConnected;
    }

    get isCreateOptionDisabled() {
        return this.sheetOption === 'create';
    }

    get isSelectOptionDisabled() {
        return this.sheetOption === 'select';
    }

    get isSheetOptionCreate() {
        return this.sheetOption === 'create';
    }

    get isSheetOptionSelect() {
        return this.sheetOption === 'select';
    }

    get hasConfigs() {
        return this.syncConfigs && this.syncConfigs.length > 0;
    }

    get hasLogs() {
        return this.logs && this.logs.length > 0;
    }

    connectedCallback() {
        this.loadData();
    }

    async loadData() {
        this.isLoading = true;
        try {
            await this.fetchConnection();
            await this.fetchStats();
            await this.fetchSyncs();
            await this.fetchObjects();
            await this.fetchLogs();
        } catch (error) {
            this.showToast('Error', 'Failed to load dashboard data: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async fetchConnection() {
        this.connection = await getGoogleConnection();
        if (this.connection) {
            this.stats.connectedEmail = this.connection.Account_Email__c;
            this.stats.connectionStatus = this.connection.Status__c;
        } else {
            this.stats.connectedEmail = 'Not Connected';
            this.stats.connectionStatus = 'Disconnected';
        }
    }

    async fetchStats() {
        const statsData = await getSyncStats();
        if (statsData) {
            this.stats = { ...this.stats, ...statsData };
        }
    }

    async fetchSyncs() {
        this.syncConfigs = await getSyncConfigs();
    }

    async fetchObjects() {
        const objList = await getSalesforceObjects();
        this.allObjects = objList;
        this.filteredObjects = objList;
    }

    async fetchLogs() {
        this.logs = await getSyncLogs({ syncId: null });
    }

    handleMenuClick(event) {
        const selectedMenu = event.currentTarget.dataset.menu;
        this.activeMenu = selectedMenu;
        
        if (selectedMenu === 'Create New Sync') {
            this.startWizard();
        } else {
            this.wizardActive = false;
            this.loadData();
        }
    }

    startWizard() {
        this.wizardActive = true;
        this.wizardStep = 1;
        this.wizardActivated = false;
        this.selectedObject = '';
        this.spreadsheetId = '';
        this.spreadsheetName = '';
        this.worksheetName = '';
        this.description = '';
        this.fieldMappings = [];
        this.syncName = '';
    }

    // Step 1: Authentication
    async connectGoogle() {
        this.isLoading = true;
        try {
            // Reusing mock connection creation for smooth visual demo
            const mockConn = await createMockConnection({
                type: 'Google Drive',
                name: 'Priya Sharma',
                email: 'priya.sharma@gmail.com'
            });
            this.connection = mockConn;
            this.showToast('Success', 'Connected with Google successfully.', 'success');
            await this.loadData();
        } catch (error) {
            this.showToast('Error', 'Failed to connect: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async disconnectGoogle() {
        this.isLoading = true;
        try {
            await disconnectGoogle();
            this.connection = null;
            this.showToast('Disconnected', 'Google Account disconnected.', 'info');
            await this.loadData();
        } catch (error) {
            this.showToast('Error', 'Failed to disconnect: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Step 2: Select Object
    handleSearchObjects(event) {
        this.searchObjQuery = event.target.value.toLowerCase();
        this.filteredObjects = this.allObjects.filter(obj => 
            obj.label.toLowerCase().includes(this.searchObjQuery) || 
            obj.value.toLowerCase().includes(this.searchObjQuery)
        );
    }

    selectObject(event) {
        this.selectedObject = event.currentTarget.dataset.value;
        // Auto-generate sync name
        this.syncName = this.selectedObject + ' Google Sheet Sync';
    }

    async nextStep() {
        if (this.wizardStep === 2 && !this.selectedObject) {
            this.showToast('Warning', 'Please select a Salesforce Object.', 'warning');
            return;
        }
        
        if (this.wizardStep === 3) {
            if (this.sheetOption === 'create' && (!this.spreadsheetName || !this.worksheetName)) {
                this.showToast('Warning', 'Spreadsheet and Worksheet Name are required.', 'warning');
                return;
            }
            if (this.sheetOption === 'select' && (!this.spreadsheetId || !this.worksheetName)) {
                this.showToast('Warning', 'Please select a Spreadsheet and Worksheet Name.', 'warning');
                return;
            }
            await this.loadFieldsAndPrepareMappings();
        }

        if (this.wizardStep < 6) {
            this.wizardStep += 1;
        }
    }

    prevStep() {
        if (this.wizardStep > 1) {
            this.wizardStep -= 1;
        }
    }

    cancelWizard() {
        this.activeMenu = 'Dashboard';
        this.wizardActive = false;
        this.loadData();
    }

    // Step 3: Google Sheet Config
    handleSheetOption(event) {
        this.sheetOption = event.target.dataset.option;
        if (this.sheetOption === 'select') {
            this.loadSpreadsheets();
        }
    }

    handleSpreadsheetName(event) { this.spreadsheetName = event.target.value; }
    handleWorksheetName(event) { this.worksheetName = event.target.value; }
    handleDescription(event) { this.description = event.target.value; }

    async loadSpreadsheets() {
        try {
            this.spreadsheets = await getGoogleSpreadsheets();
        } catch (error) {
            this.showToast('Error', 'Failed to load Spreadsheets: ' + error.message, 'error');
        }
    }

    async handleSpreadsheetChange(event) {
        this.spreadsheetId = event.target.value;
        const selectedSheet = this.spreadsheets.find(s => s.value === this.spreadsheetId);
        this.spreadsheetName = selectedSheet ? selectedSheet.label : '';
        this.loadWorksheets();
    }

    async loadWorksheets() {
        try {
            this.worksheets = await getGoogleWorksheets({ spreadsheetId: this.spreadsheetId });
        } catch (error) {
            this.showToast('Error', 'Failed to load worksheets: ' + error.message, 'error');
        }
    }

    handleWorksheetChange(event) {
        this.worksheetName = event.target.value;
    }

    // Step 4: Field Mapping
    async loadFieldsAndPrepareMappings() {
        this.isLoading = true;
        try {
            const fields = await getObjectFields({ objectName: this.selectedObject });
            this.objectFields = fields;
            
            // Auto map initial common fields
            this.fieldMappings = fields.slice(0, 10).map(f => {
                return {
                    sfField: f.value,
                    sfLabel: f.label,
                    sfType: f.type,
                    sheetColumn: this.cleanColumnName(f.label)
                };
            });
        } catch (error) {
            this.showToast('Error', 'Failed to load object fields: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    cleanColumnName(label) {
        return label.replace(/[^a-zA-Z0-9 ]/g, '');
    }

    handleMappingChange(event) {
        const sfField = event.target.dataset.field;
        const sheetCol = event.target.value;
        
        this.fieldMappings = this.fieldMappings.map(m => {
            if (m.sfField === sfField) {
                return { ...m, sheetColumn: sheetCol };
            }
            return m;
        });
    }

    autoMapFields() {
        this.fieldMappings = this.objectFields.slice(0, 12).map(f => {
            return {
                sfField: f.value,
                sfLabel: f.label,
                sfType: f.type,
                sheetColumn: f.label
            };
        });
        this.showToast('Auto Map', 'Fields mapped automatically.', 'success');
    }

    // Step 5: Sync Settings
    handleDirectionChange(event) {
        this.syncDirection = event.target.value;
    }
    handleFrequencyChange(event) {
        this.syncFrequency = event.target.value;
    }
    handleConflictChange(event) {
        this.conflictResolution = event.target.value;
    }
    handleDeleteChange(event) {
        this.deleteBehavior = event.target.value;
    }
    handleRetryAttempts(event) {
        this.retryAttempts = parseInt(event.target.value, 10);
    }
    handleRetryInterval(event) {
        this.retryInterval = event.target.value;
    }

    // Step 6: Review & Activate
    async activateSync() {
        this.isLoading = true;
        try {
            const result = await saveSyncConfig({
                syncId: this.selectedSyncId,
                name: this.syncName,
                obj: this.selectedObject,
                spreadsheetName: this.spreadsheetName,
                spreadsheetId: this.spreadsheetId || 'mock_sheet_id_' + Math.floor(Math.random() * 10000),
                worksheetName: this.worksheetName,
                description: this.description,
                direction: this.syncDirection,
                frequency: this.syncFrequency,
                fieldMappingJson: JSON.stringify(this.fieldMappings),
                conflictResolution: this.conflictResolution,
                deleteBehavior: this.deleteBehavior,
                retryAttempts: this.retryAttempts,
                retryInterval: this.retryInterval,
                status: 'Active'
            });

            this.selectedSyncId = result.Id;
            this.wizardActivated = true;
            this.showToast('Success', 'Integration Sync Activated Successfully!', 'success');
        } catch (error) {
            this.showToast('Error', 'Activation failed: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Actions on Dashboard
    async handleToggleSync(event) {
        const syncId = event.currentTarget.dataset.id;
        try {
            await toggleSyncStatus({ syncId: syncId });
            this.showToast('Success', 'Sync status updated.', 'success');
            await this.loadData();
        } catch (error) {
            this.showToast('Error', 'Failed to toggle status: ' + error.message, 'error');
        }
    }

    async handleSyncNow(event) {
        const syncId = event.currentTarget.dataset.id;
        this.isLoading = true;
        try {
            await triggerManualSync({ syncId: syncId });
            this.showToast('Sync Triggered', 'Manual sync executed successfully.', 'success');
            await this.loadData();
        } catch (error) {
            this.showToast('Error', 'Sync failed: ' + error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleDeleteSync(event) {
        const syncId = event.currentTarget.dataset.id;
        if (confirm('Are you sure you want to delete this sync configuration?')) {
            try {
                await deleteSyncConfig({ syncId: syncId });
                this.showToast('Deleted', 'Sync configuration removed.', 'success');
                await this.loadData();
            } catch (error) {
                this.showToast('Error', 'Delete failed: ' + error.message, 'error');
            }
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title: title,
                message: message,
                variant: variant
            })
        );
    }
}