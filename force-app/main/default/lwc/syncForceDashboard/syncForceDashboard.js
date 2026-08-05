import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getSlackAuthUrl from '@salesforce/apex/SyncForceController.getSlackAuthUrl';
import getGoogleDriveAuthUrl from '@salesforce/apex/SyncForceController.getGoogleDriveAuthUrl';
import activateWorkflow from '@salesforce/apex/SyncForceController.activateWorkflow';
import getWorkflows from '@salesforce/apex/SyncForceController.getWorkflows';
import getConnections from '@salesforce/apex/SyncForceController.getConnections';
import getExecutionLogs from '@salesforce/apex/SyncForceController.getExecutionLogs';
import toggleWorkflowStatus from '@salesforce/apex/SyncForceController.toggleWorkflowStatus';
import deleteWorkflow from '@salesforce/apex/SyncForceController.deleteWorkflow';
import deleteConnection from '@salesforce/apex/SyncForceController.deleteConnection';
import getWorkflowDetails from '@salesforce/apex/SyncForceController.getWorkflowDetails';
import getObjectFields from '@salesforce/apex/SyncForceController.getObjectFields';
import getSlackScopes from '@salesforce/apex/SyncForceController.getSlackScopes';
import getAppScopes from '@salesforce/apex/SyncForceController.getAppScopes';
import getAllObjects from '@salesforce/apex/SyncForceController.getAllObjects';
import createMockConnection from '@salesforce/apex/SyncForceController.createMockConnection';
import getGoogleCalendarConnectionStatus from '@salesforce/apex/GoogleCalendarController.getConnectionStatus';
import disconnectCalendar from '@salesforce/apex/GoogleCalendarController.disconnectCalendar';
import saveGoogleCalendarConnection from '@salesforce/apex/GoogleCalendarController.saveConnection';
import getGoogleCalendarAuthUrl from '@salesforce/apex/SyncForceController.getGoogleCalendarAuthUrl';
import getJiraAuthUrl from '@salesforce/apex/SyncForceController.getJiraAuthUrl';
import getShopifyAuthUrl from '@salesforce/apex/SyncForceController.getShopifyAuthUrl';

export default class SyncForceDashboard extends LightningElement {
    @track currentPage = 'builder';
    @track builderStep = 1; // Default to step 1 to display wizard first
    @track isAuthSuccess = false;
    @track isTriggerExpanded = true;
    @track isActionExpanded = false;
    @track isMappingExpanded = false;
    @track workflows = [];
    @track connections = [];
    @track logs = [];
    @track selectedApp = 'Slack';
    @track isShopifySyncOpen = false;
    @track channelOptions = [];
    @track objectFields = [];
    @track objectOptions = [];
    @track showObjectDropdown = false;
    @track objectSearchInput = '';
    @track isObjectFocused = false;
    @track appSearchKey = '';
    
    @track activeStep = null; // null, 'trigger', 'action'
    @track activeTab = 'setup'; // 'setup', 'configure', 'test'
    @track isChangingApp = false;
    
    @track panX = 0;
    @track panY = 0;
    isPanning = false;
    startX = 0;
    startY = 0;
    vfSessionReady = false; // Tracks whether the VF domain session iframe has loaded

    
    // Connections Page State
    @track isAddModalOpen = false;
    @track isSwitchModalOpen = false;
    isShopifyLoginModalOpen = false;
    shopifyStoreUrl = '';
    @track isPermissionsModalOpen = false;
    hasAutoOpenedShopify = false;
    @track selectedConn = {};
    @track selectedScopes = [];
    @track activeDropdownId = null;

    @track workflow = {
        id: null,
        name: '',
        object: '',
        event: '',
        action: '',
        channel: '',
        message: '',
        conditionRequirement: 'None',
        conditions: [
            { id: Date.now(), field: '', operator: 'equals', value: '' }
        ]
    };

    operatorOptions = [
        { label: 'Equals', value: 'equals' },
        { label: 'Not Equals', value: 'not_equals' },
        { label: 'Contains', value: 'contains' },
        { label: 'Not Contains', value: 'not_contains' },
        { label: 'Greater Than', value: 'greater_than' },
        { label: 'Less Than', value: 'less_than' }
    ];

    availableApps = [
        { name: 'Shopify', isShopify: true, iconClass: 'wizard-app-icon-wrapper shopify', iconStyle: 'background-color: #f3fdf4; border: 1px solid #95BF47;' },
        { name: 'Shopify 2', isShopify2: true, iconClass: 'wizard-app-icon-wrapper shopify', iconStyle: 'background-color: #f3fdf4; border: 1px solid #95BF47;' },
        { name: 'Slack', isSlack: true, iconClass: 'wizard-app-icon-wrapper slack' },
        { name: 'Gmail', isGmail: true, iconClass: 'wizard-app-icon-wrapper gmail' },
        { name: 'Google Drive', isGoogleDrive: true, iconClass: 'wizard-app-icon-wrapper googledrive' },
        { name: 'Google Calendar', isGoogleCalendar: true, iconClass: 'wizard-app-icon-wrapper googlecalendar' },
        { name: 'Jira', isJira: true, iconClass: 'wizard-app-icon-wrapper jira' },
        { name: 'HubSpot', isHubSpot: true, iconClass: 'wizard-app-icon-wrapper hubspot' },
        { name: 'QuickBooks', isQuickBooks: true, iconClass: 'wizard-app-icon-wrapper quickbooks' }
    ];

    // Navigation Helpers

    triggerSource = 'Salesforce'; // 'Salesforce' or 'External'

    get isTriggerSourceSalesforce() {
        return this.triggerSource === 'Salesforce';
    }

    get isTriggerSourceExternal() {
        return this.triggerSource === 'External';
    }

    get triggerSourceSalesforceClass() {
        return this.isTriggerSourceSalesforce ? 'slds-button slds-button_brand' : 'slds-button slds-button_neutral';
    }

    get triggerSourceExternalClass() {
        return this.isTriggerSourceExternal ? 'slds-button slds-button_brand' : 'slds-button slds-button_neutral';
    }

    setTriggerSourceSalesforce() {
        this.triggerSource = 'Salesforce';
        this.workflow = { ...this.workflow, triggerApp: null, event: null };
    }

    
    
    setTriggerSourceExternal() {
        this.triggerSource = 'External';
        this.workflow = { ...this.workflow, object: null, event: null, triggerApp: null };
    }

    handleActionChange(event) {
        this.workflow = { ...this.workflow, action: event.detail.value };
    }

    handleObjectChange(event) {
        this.workflow = { ...this.workflow, object: event.detail.value };
    }

    handleTriggerAppSelect(event) {
        const selectedAppName = event.currentTarget.dataset.name;
        this.workflow = { ...this.workflow, triggerApp: selectedAppName, event: null };
    }

    
    get salesforceActionOptions() {
        return [
            { label: 'Create Record', value: 'create' },
            { label: 'Update Record', value: 'update' }
        ];
    }

    get salesforceObjectOptions() {
        return [
            { label: 'Contact', value: 'Contact' },
            { label: 'Product2', value: 'Product2' },
            { label: 'Order', value: 'Order' }
        ];
    }

    get salesforceFieldOptions() {
        return [
            { label: 'First Name', value: 'FirstName' },
            { label: 'Last Name', value: 'LastName' },
            { label: 'Email', value: 'Email' },
            { label: 'Phone', value: 'Phone' }
        ];
    }

    get shopifyValueOptions() {
        return [
            { label: 'Customer First Name', value: 'customer.first_name' },
            { label: 'Customer Last Name', value: 'customer.last_name' },
            { label: 'Customer Email', value: 'customer.email' },
            { label: 'Customer Phone', value: 'customer.phone' }
        ];
    }

    
    get salesforceActionOptions() {
        return [
            { label: 'Create Record', value: 'create' },
            { label: 'Update Record', value: 'update' }
        ];
    }

    get salesforceObjectOptions() {
        return [
            { label: 'Contact', value: 'Contact' },
            { label: 'Product2', value: 'Product2' },
            { label: 'Order', value: 'Order' }
        ];
    }

    get salesforceFieldOptions() {
        return [
            { label: 'First Name', value: 'FirstName' },
            { label: 'Last Name', value: 'LastName' },
            { label: 'Email', value: 'Email' },
            { label: 'Phone', value: 'Phone' }
        ];
    }

    get shopifyValueOptions() {
        return [
            { label: 'Customer First Name', value: 'customer.first_name' },
            { label: 'Customer Last Name', value: 'customer.last_name' },
            { label: 'Customer Email', value: 'customer.email' },
            { label: 'Customer Phone', value: 'customer.phone' }
        ];
    }

    get externalTriggerEventOptions() {


        if (this.workflow.triggerApp === 'Shopify') {
            return [
                { label: 'A Customer is Created', value: 'customers/create' },
                { label: 'A Customer is Updated', value: 'customers/update' },
                { label: 'A Product is Created', value: 'products/create' },
                { label: 'An Order is Created', value: 'orders/create' }
            ];
        }
        return [];
    }


    get isActionStepSalesforce() {
        return this.triggerSource === 'External';
    }


    triggerSource = 'Salesforce'; // 'Salesforce' or 'External'

    get isTriggerSourceSalesforce() {
        return this.triggerSource === 'Salesforce';
    }

    get isTriggerSourceExternal() {
        return this.triggerSource === 'External';
    }

    get triggerSourceSalesforceClass() {
        return this.isTriggerSourceSalesforce ? 'slds-button slds-button_brand' : 'slds-button slds-button_neutral';
    }

    get triggerSourceExternalClass() {
        return this.isTriggerSourceExternal ? 'slds-button slds-button_brand' : 'slds-button slds-button_neutral';
    }

    setTriggerSourceSalesforce() {
        this.triggerSource = 'Salesforce';
        this.workflow = { ...this.workflow, triggerApp: null, event: null };
    }

    setTriggerSourceExternal() {
        this.triggerSource = 'External';
        this.workflow = { ...this.workflow, object: null, event: null };
    }

    handleTriggerAppSelect(event) {
        const selectedAppName = event.currentTarget.dataset.name;
        this.workflow = { ...this.workflow, triggerApp: selectedAppName, event: null };
    }

    get externalTriggerEventOptions() {
        if (this.workflow.triggerApp === 'Shopify') {
            return [
                { label: 'A Customer is Created', value: 'customers/create' },
                { label: 'A Customer is Updated', value: 'customers/update' },
                { label: 'A Product is Created', value: 'products/create' },
                { label: 'An Order is Created', value: 'orders/create' }
            ];
        }
        return [];
    }


    get isActionStepSalesforce() {
        return this.triggerSource === 'External';
    }

    get isDashboard() { return this.currentPage === 'dashboard'; }
    get isWorkflows() { return this.currentPage === 'workflows'; }
    get isBuilder() { return this.currentPage === 'builder'; }
    get isConnections() { return this.currentPage === 'connections'; }
    get isLogs() { return this.currentPage === 'logs'; }

    // Builder Step Helpers
    get isBuilderStep1() { return this.builderStep === 1; }
    get isBuilderStep2() { return this.builderStep === 2; }
    get isBuilderStep3() { return this.builderStep === 3; }

    get isSlack() { return this.selectedApp === 'Slack'; }
    get isGmail() { return this.selectedApp === 'Gmail'; }
    get isGoogleDrive() { return this.selectedApp === 'Google Drive'; }
    get isQuickBooks() { return this.selectedApp === 'QuickBooks'; }
    get isShopify() { return this.selectedApp === 'Shopify'; }
    get isShopify2() { return this.selectedApp === 'Shopify 2'; }
    get isHubSpot() { return this.selectedApp === 'HubSpot'; }
    get isJira() { return this.selectedApp === 'Jira'; }
    get isWebhook() { return this.selectedApp === 'Webhook'; }
    get isGoogleCalendar() { return this.selectedApp === 'Google Calendar'; }
    get isSlackOrGmail() { return this.isSlack || this.isGmail; }
    get isSlackOrGoogleDrive() { return this.isSlack || this.isGoogleDrive || this.isGoogleCalendar || this.isJira || this.isShopify || this.isShopify2; }
    get configHeaderIconClass() {
        const app = this.selectedApp || 'Slack';
        let cls = 'config-header-icon ';
        if (app === 'Slack') cls += 'slack';
        else if (app === 'Google Drive') cls += 'googledrive';
        else if (app === 'Google Calendar') cls += 'googlecalendar';
        else if (app === 'Gmail') cls += 'gmail';
        else if (app === 'QuickBooks') cls += 'quickbooks';
        else if (app === 'HubSpot') cls += 'hubspot';
        else if (app === 'Jira') cls += 'jira';
        else if (app === 'Webhook') cls += 'webhook';
        else if (app === 'Shopify' || app === 'Shopify 2') cls += 'shopify';
        return cls;
    }
    get isSlackConfigVisible() {
        return this.isActionStepSelected && this.isSlack;
    }

    get isGoogleDriveConfigVisible() {
        return this.isActionStepSelected && this.isGoogleDrive;
    }

    /** True when the action app is neither Slack nor Google Drive nor Jira (e.g. Gmail, HubSpot, QuickBooks).
     *  Used in template to avoid nested if:false conditions which cause LWC HTML parse errors. */
    get isOtherApp() {
        return this.isActionStepSelected && !this.isSlack && !this.isGoogleDrive && !this.isGoogleCalendar && !this.isJira && !this.isShopify && !this.isShopify2;
    }

    get isInlineConfigVisible() {
        return this.isTriggerStepSelected || (this.isActionStepSelected && !this.isSlack && !this.isGoogleDrive && !this.isGoogleCalendar && !this.isJira);
    }

    get isMessageMappingVisible() {
        return true;
    }

    get isStep1Completed() { return this.builderStep > 1; }
    get isStep2Completed() { return this.builderStep > 2 || this.isAuthSuccess; }

    get isSetupTab() { return this.activeTab === 'setup'; }
    get isConfigureTab() { return this.activeTab === 'configure'; }
    get isTestTab() { return this.activeTab === 'test'; }

    get isGoogleDrive() { return this.selectedApp === 'Google Drive'; }
    get isGoogleCalendar() { return this.selectedApp === 'Google Calendar'; }

    get canvasPanelClass() {
        return this.activeStep ? 'canvas-panel-split' : 'canvas-panel-only';
    }

    get contentClass() {
        return `sf-content ${this.currentPage === 'builder' ? 'builder-no-padding' : ''}`;
    }

    get isActionSelected() {
        return !!this.workflow.action;
    }

    get selectedActionLabel() {
        if (!this.workflow.action) return '';
        const opt = this.actionOptions.find(o => o.value === this.workflow.action);
        return opt ? opt.label : this.workflow.action;
    }

    get selectedChannelLabel() {
        if (!this.workflow.channel) return '';
        const opt = this.channelOptions.find(o => o.value === this.workflow.channel);
        return opt ? opt.label : this.workflow.channel;
    }

    get actionOptions() {
        const app = this.selectedApp || 'Slack';
        switch (app) {
            case 'Slack':
                return [ 
                    { label: 'Send channel message', value: 'Slack Message' },
                    { label: 'Send Direct Message to User', value: 'Slack DM' },
                    { label: 'Invite User to Channel', value: 'Slack Invite' }
                ];
            case 'Gmail':
                return [ { label: 'Send email', value: 'Gmail Email' } ];
            case 'Google Drive':
                return [
                    { label: 'Create Folder', value: 'Google Drive Create Folder' },
                    { label: 'Upload File', value: 'Google Drive Upload File' }
                ];
            case 'QuickBooks':
                return [ { label: 'Create customer', value: 'QB Customer' } ];
            case 'Shopify':
                return [ { label: 'Create Customer', value: 'Shopify Create Customer' }, { label: 'Create Product', value: 'Shopify Create Product' }, { label: 'Create Order', value: 'Shopify Create Order' } ];
            case 'HubSpot':
                return [ { label: 'Create contact', value: 'HubSpot Contact' } ];
            case 'Jira':
                return [ { label: 'Create issue', value: 'Jira Issue' } ];
            case 'Google Calendar':
                return [ { label: 'Manage calendar', value: 'Google Calendar Manage' } ];
            default:
                return [ { label: 'Send message', value: 'Default Action' } ];
        }
    }

    get channelLabel() {
        const app = this.selectedApp || 'Slack';
        switch (app) {
            case 'Gmail': return 'RECIPIENT EMAIL';
            case 'Jira': return 'JIRA PROJECT';
            case 'HubSpot': return 'CONTACT LIST';
            case 'QuickBooks': return 'CUSTOMER ACCOUNT';
            case 'Shopify': return 'STORE';
            default: return 'CHANNEL';
        }
    }

    get channelPlaceholder() {
        const app = this.selectedApp || 'Slack';
        switch (app) {
            case 'Gmail': return 'Select or enter email';
            case 'Jira': return 'Select Jira project';
            case 'HubSpot': return 'Select contact list';
            case 'QuickBooks': return 'Select customer';
            case 'Shopify': return 'Select Shopify Store';
            default: return 'Select channel';
        }
    }

    get isContinueDisabled() {
        if (this.activeStep === 'trigger') {
            if (this.activeTab === 'setup') {
                return !this.workflow.event || !this.workflow.object;
            }
        }
        if (this.activeStep === 'action') {
            if (this.activeTab === 'setup') {
                return !this.workflow.action;
            }
            if (this.activeTab === 'configure') {
                if (this.isGoogleDrive) {
                    if (this.workflow.action === 'Google Drive Create Folder') {
                        return !this.workflow.message;
                    }
                    if (this.workflow.action === 'Google Drive Upload File') {
                        return false;
                    }
                }
                return !this.workflow.channel || !this.workflow.message;
            }
        }
        return false;
    }

    get isTriggerStepSelected() {
        return this.activeStep === 'trigger';
    }

    get isActionStepSelected() {
        return this.activeStep === 'action';
    }

    get setupTabClass() { return `config-tab ${this.activeTab === 'setup' ? 'active' : ''}`; }
    get configureTabClass() { return `config-tab ${this.activeTab === 'configure' ? 'active' : ''}`; }
    get testTabClass() { return `config-tab ${this.activeTab === 'test' ? 'active' : ''}`; }

    get triggerCardClass() {
        let classes = 'builder-step-card';
        if (this.activeStep === 'trigger') {
            classes += ' selected';
        } else if (this.workflow.object && this.workflow.event) {
            classes += ' configured';
        }
        return classes;
    }

    get actionCardClass() {
        let classes = 'builder-step-card';
        if (this.activeStep === 'action') {
            classes += ' selected';
        } else if (this.workflow.channel && this.workflow.message) {
            classes += ' configured';
        }
        return classes;
    }

    get isTriggerConfigured() {
        if (this.isTriggerSourceExternal) {
            return !!(this.workflow.triggerApp && this.workflow.event);
        }
        return !!(this.workflow.object && this.workflow.event);
    }

    get isActionConfigured() {
        if (this.isActionStepSalesforce) {
            return !!(this.workflow.action && this.workflow.object && this.workflow.sfField && this.workflow.extField);
        }

        if (this.isActionStepSalesforce) {
            return !!(this.workflow.action && this.workflow.object && this.workflow.sfField && this.workflow.extField);
        }

        if (this.isGoogleDrive) {
            if (this.workflow.action === 'Google Drive Create Folder') {
                return !!this.workflow.message;
            }
            if (this.workflow.action === 'Google Drive Upload File') {
                return true;
            }
        }
        if (this.isGoogleCalendar) {
            return true;
        }
        return !!(this.workflow.channel && this.workflow.message);
    }



    get isStepSelected() {
        return !!this.activeStep;
    }

    get triggerAccountInitials() {
        return 'SF';
    }

    get triggerAccountEmail() {
        return 'bhavya.s.aa@agentforce.com';
    }

    get actionAccountInitials() {
        const conn = this.connections.find(c => c.Type__c === this.selectedApp && c.Status__c === 'Active');
        if (conn && conn.Account_Name__c) {
            return conn.Account_Name__c.substring(0, 2).toUpperCase();
        }
        return 'SW';
    }

    get actionAccountEmail() {
        const conn = this.connections.find(c => c.Type__c === this.selectedApp && c.Status__c === 'Active');
        if (conn) {
            return conn.Account_Name__c || conn.Account_Email__c || 'Connected Account';
        }
        return 'SyncForce Workspace';
    }

    get isActionAppConnected() {
        return this.connections.some(c => c.Type__c === this.selectedApp && c.Status__c === 'Active');
    }


    get currentPageTitle() {
        const titles = { dashboard: 'Dashboard', workflows: 'Workflows', builder: 'Create Workflow', connections: 'Connections', logs: 'Logs' };
        return titles[this.currentPage];
    }

    // Stepper Classes
    get step1Class() { return `step-item ${this.builderStep === 1 ? 'active' : ''} ${this.builderStep > 1 ? 'completed' : ''}`; }
    get step2Class() { return `step-item ${this.builderStep === 2 ? 'active' : ''} ${this.builderStep > 2 ? 'completed' : ''}`; }
    get step3Class() { return `step-item ${this.builderStep === 3 ? 'active' : ''}`; }

    isTriggerExpanded = true;
    isActionExpanded = false;
    isMappingExpanded = false;

    get mappedFieldsCount() {
        if (!this.workflow.message) return 0;
        const matches = this.workflow.message.match(/\{\{.*?\}\}/g);
        return matches ? [...new Set(matches)].length : 0;
    }

    toggleTrigger() { this.isTriggerExpanded = !this.isTriggerExpanded; }
    toggleAction() { this.isActionExpanded = !this.isActionExpanded; }
    toggleMapping() { this.isMappingExpanded = !this.isMappingExpanded; }

    get triggerNodeClass() { return `wf-node ${this.isTriggerExpanded ? 'active' : ''}`; }
    get actionNodeClass() { return `wf-node ${this.isActionExpanded ? 'active' : ''}`; }
    get mappingNodeClass() { return `wf-node ${this.isMappingExpanded ? 'active' : ''}`; }
    get triggerIcon() { return this.isTriggerExpanded ? 'utility:chevronup' : 'utility:chevrondown'; }
    get actionIcon() { return this.isActionExpanded ? 'utility:chevronup' : 'utility:chevrondown'; }
    get mappingIcon() { return this.isMappingExpanded ? 'utility:chevronup' : 'utility:chevrondown'; }

    get stepLine1Class() { return `step-line ${this.builderStep > 1 ? 'completed' : ''}`; }
    get stepLine2Class() { return `step-line ${this.builderStep > 2 ? 'completed' : ''}`; }

    // Sidebar Classes
    get workflowsNavClass() { return `sb-item ${this.currentPage === 'workflows' ? 'active' : ''}`; }
    get newWorkflowNavClass() { return `sb-item ${this.currentPage === 'builder' ? 'active' : ''}`; }
    get connectionsNavClass() { return `sb-item ${this.currentPage === 'connections' ? 'active' : ''}`; }
    get logsNavClass() { return `sb-item ${this.currentPage === 'logs' ? 'active' : ''}`; }
    get dashboardNavClass() { return `sb-item ${this.currentPage === 'dashboard' ? 'active' : ''}`; }

    get workflowCount() { return this.workflows.length; }
    get logCount() { return this.logs.length; }
    get totalRuns() { return this.logs.length; }
    get activeWorkflows() { return this.workflows.filter(w => w.Status__c === 'Active').length; }
    get connectionCount() { return this.connections.length; }

    get enrichedConnections() {
        return this.connections.map(conn => {
            let iconName = 'utility:connected_apps';
            let subtitle = 'API Integration';
            let initials = conn.Account_Name__c ? conn.Account_Name__c.substring(0, 2).toUpperCase() : 'NA';
            let typeLower = conn.Type__c ? conn.Type__c.replace(/\s+/g, '').toLowerCase() : 'default';

            if (conn.Type__c === 'Slack') {
                iconName = 'standard:slack';
                subtitle = 'Messaging - OAuth 2.0';
            } else if (conn.Type__c === 'Google Drive') {
                iconName = 'utility:connected_apps';
                subtitle = 'Cloud Storage - OAuth 2.0';
            } else if (conn.Type__c === 'Google Calendar') {
                iconName = 'utility:connected_apps';
                subtitle = 'Scheduling - OAuth 2.0';
            } else if (conn.Type__c === 'Gmail') {
                iconName = 'standard:email';
                subtitle = 'Email - OAuth 2.0';
            } else if (conn.Type__c === 'HubSpot') {
                iconName = 'standard:opportunity'; // fallback icon
                subtitle = 'CRM - API Key';
            } else if (conn.Type__c === 'Jira') {
                iconName = 'standard:client';
                subtitle = 'Issue Tracking - API Key';
            } else if (conn.Type__c === 'QuickBooks') {
                iconName = 'standard:account';
                subtitle = 'Accounting - API Token';
            } else if (conn.Type__c === 'Webhook') {
                iconName = 'standard:service_contract';
                subtitle = 'Custom Event Hook';
            } else if (conn.Type__c === 'Shopify') {
                iconName = 'standard:store';
                subtitle = 'E-Commerce - OAuth 2.0';
            }

            const isActive = conn.Status__c === 'Active';
            
            return {
                ...conn,
                iconName,
                subtitle,
                initials,
                isActive,
                isGoogleDrive: conn.Type__c === 'Google Drive',
                isGoogleCalendar: conn.Type__c === 'Google Calendar',
                isGoogleDriveOrCalendar: conn.Type__c === 'Google Drive' || conn.Type__c === 'Google Calendar',
                isShopify: conn.Type__c === 'Shopify',
                cardClass: `conn-card ${isActive ? 'active' : ''}`,
                iconContainerClass: `conn-icon-container ${typeLower}`,
                iconClass: `conn-icon ${typeLower}`,
                avatarClass: `conn-account-avatar ${typeLower}`,
                statusDotClass: isActive ? 'status-dot active' : 'status-dot error',
                displayStatus: isActive ? 'Active' : 'Needs attention',
                statusBadgeClass: isActive ? 'conn-badge-status success' : 'conn-badge-status warning',
                badgeClass: isActive ? 'conn-badge' : 'conn-badge warning-badge',
                isMenuOpen: this.activeDropdownId === conn.Id,
                workflowCount: conn.Workflows__r ? conn.Workflows__r.length : 0,
                lastSync: isActive ? 'Just now' : 'Token expired'
            };
        });
    }

    handleConnMenuClick(event) {
        const id = event.currentTarget.dataset.id;
        this.activeDropdownId = this.activeDropdownId === id ? null : id;
    }

    openSwitchModal(event) {
        const id = event.currentTarget.dataset.id;
        this.selectedConn = this.enrichedConnections.find(c => c.Id === id);
        this.isSwitchModalOpen = true;
        this.activeDropdownId = null;
    }

    handleReconnect(event) {
        const id = event.currentTarget.dataset.id;
        this.selectedConn = this.enrichedConnections.find(c => c.Id === id);
        this.activeDropdownId = null;
        if (this.selectedConn.Type__c === 'Slack') {
            this.handleSlackConnect();
        } else if (this.selectedConn.Type__c === 'Google Drive') {
            this.handleGoogleDriveConnect();
        } else if (this.selectedConn.Type__c === 'Google Calendar') {
            this.handleGoogleCalendarConnect();
        } else if (this.selectedConn.Type__c === 'Jira') {
            this.handleJiraConnect();
        } else if (this.selectedConn.Type__c === 'Shopify') {
            this.handleShopifyConnect();
        } else {
            this.addMockConnectionInline(this.selectedConn.Type__c);
        }
    }

    /**
     * Handles workflow property changes bubbled up from child config components
     * (syncForceSlackConfig, syncForceGoogleDriveConfig).
     * Merges the partial change object into the parent workflow state.
     */
    handleChildWorkflowChange(event) {
        const changes = event.detail;
        this.workflow = { ...this.workflow, ...changes };
    }

    /**
     * Handles reconnect requests from child config components.
     * Triggers the appropriate OAuth flow based on the currently selected app.
     */
    handleChildReconnect(event) {
        const appType = (event.detail && event.detail.type) ? event.detail.type : this.selectedApp;
        if (appType === 'Slack') {
            this.handleSlackConnect();
        } else if (appType === 'Google Drive') {
            this.handleGoogleDriveConnect();
        } else if (appType === 'Jira') {
            this.handleJiraConnect();
        } else if (appType === 'Shopify') {
            this.handleShopifyConnect();
        } else {
            this.addMockConnectionInline(appType);
        }
    }


    async handleRemoveConnection(event) {
        const connId = event.currentTarget.dataset.id;
        const conn = this.enrichedConnections.find(c => c.Id === connId);
        if (confirm('Are you sure you want to remove this connection?')) {
            try {
                if (conn && conn.Type__c === 'Google Calendar') {
                    await disconnectCalendar();
                } else {
                    await deleteConnection({ connectionId: connId });
                }
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Connection removed successfully', variant: 'success' }));
                this.activeDropdownId = null;
                await this.fetchData();
            } catch (error) {
                console.error('Error removing connection', error);
                this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to remove connection', variant: 'error' }));
            }
        }
    }

    
    async handleDisconnectConnection(event) {
        const connId = event.currentTarget.dataset.id;
        const conn = this.enrichedConnections.find(c => c.Id === connId);
        if (confirm('Are you sure you want to disconnect ' + (conn ? conn.Type__c : 'this connection') + '?')) {
            try {
                if (conn && conn.Type__c === 'Google Calendar') {
                    await disconnectCalendar();
                } else {
                    await deleteConnection({ connectionId: connId });
                }
                this.dispatchEvent(new ShowToastEvent({ title: 'Disconnected', message: (conn ? conn.Type__c : 'Connection') + ' has been disconnected successfully', variant: 'success' }));
                this.activeDropdownId = null;
                this.isAuthSuccess = false;
                await this.fetchData();
            } catch (error) {
                console.error('Error disconnecting', error);
                this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to disconnect: ' + (error.body ? error.body.message : error.message || error), variant: 'error' }));
            }
        }
    }

    async openPermissionsModal(event) {
        const id = event.currentTarget.dataset.id;
        this.selectedConn = this.enrichedConnections.find(c => c.Id === id);
        
        if (this.selectedConn.Type__c === 'Slack') {
            try {
                const scopesStr = await getSlackScopes();
                this.selectedScopes = scopesStr ? scopesStr.split(',').map(s => s.trim()) : [];
            } catch(e) {
                this.selectedScopes = [];
            }
        } else if (this.selectedConn.Type__c === 'Google Drive') {
            try {
                const scopesStr = await getAppScopes({ appName: 'Google Drive' });
                this.selectedScopes = scopesStr ? scopesStr.split(' ').map(s => s.trim()) : [];
            } catch(e) {
                this.selectedScopes = [];
            }
        } else {
            this.selectedScopes = ['Basic Access']; // Fallback for other apps
        }
        
        this.isPermissionsModalOpen = true;
        this.activeDropdownId = null;
    }

    closeModals() {
        this.isAddModalOpen = false;
        this.isSwitchModalOpen = false;
        this.isShopifyLoginModalOpen = false;
        this.isPermissionsModalOpen = false;
    }

    openAddModal() {
        this.isAddModalOpen = true;
    }

    get mappingFields() {
        const objName = this.workflow.object || 'Lead';
        
        if (this.objectFields && this.objectFields.length > 0) {
            const popularFields = [];
            const otherFields = [];
            
            for (const f of this.objectFields) {
                const nameLower = f.value.toLowerCase();
                
                let isPopular = false;
                if (nameLower === 'name' || nameLower === 'subject' || nameLower === 'title' || nameLower === 'company') {
                    isPopular = true;
                } else if (nameLower.includes('email') || nameLower.includes('phone') || nameLower.includes('status') || nameLower.includes('stage')) {
                    isPopular = true;
                } else if (nameLower === 'firstname' || nameLower === 'lastname') {
                    isPopular = true;
                }
                
                let icon = 'Aa';
                if (f.type === 'picklist') icon = '≡';
                else if (f.type === 'phone') icon = '#';
                else if (f.type === 'email') icon = '@';
                else if (f.type === 'number' || f.type === 'currency') icon = '12';
                else if (f.type === 'date' || f.type === 'datetime') icon = '📅';
                
                const pill = {
                    label: `${objName}.${f.label}`,
                    value: `{{${objName}.${f.value}}}`,
                    type: f.type,
                    icon: icon
                };
                
                if (isPopular) {
                    popularFields.push(pill);
                } else {
                    otherFields.push(pill);
                }
            }
            
            const combined = [...popularFields, ...otherFields];
            return combined.slice(0, 8);
        }
        
        return [
            { label: `${objName}.Name`, value: `{{${objName}.Name}}`, type: 'text', icon: 'Aa' },
            { label: `${objName}.Email`, value: `{{${objName}.Email}}`, type: 'email', icon: '@' },
            { label: `${objName}.Company`, value: `{{${objName}.Company}}`, type: 'text', icon: 'Aa' },
            { label: `${objName}.Status`, value: `{{${objName}.Status}}`, type: 'picklist', icon: '≡' },
            { label: `${objName}.Phone`, value: `{{${objName}.Phone}}`, type: 'phone', icon: '#' },
            { label: `${objName}.LeadSource`, value: `{{${objName}.LeadSource}}`, type: 'picklist', icon: '≡' },
            { label: `${objName}.Title`, value: `{{${objName}.Title}}`, type: 'text', icon: 'Aa' }
        ];
    }

    @track showFieldDropdown = false;
    @track fieldSearchKey = '';

    get filteredFields() {
        const fields = this.objectFields && this.objectFields.length > 0 ? this.objectFields.map(f => {
            let icon = 'Aa';
            if (f.type === 'picklist') icon = '≡';
            if (f.type === 'phone') icon = '#';
            if (f.type === 'email') icon = '@';
            if (f.type === 'number' || f.type === 'currency') icon = '12';
            if (f.type === 'date' || f.type === 'datetime') icon = '📅';

            return {
                label: `${this.workflow.object}.${f.label}`,
                value: `{{${this.workflow.object}.${f.value}}}`,
                icon: icon,
                isPinned: this.mappingFields.some(p => p.value === `{{${this.workflow.object}.${f.value}}}`)
            };
        }) : [];

        if (!this.fieldSearchKey) return fields;
        return fields.filter(f => f.label.toLowerCase().includes(this.fieldSearchKey.toLowerCase()));
    }


    toggleFieldDropdown() { this.showFieldDropdown = true; }
    handleFieldBlur() { 
        // Small delay to allow click on dropdown item to register
        setTimeout(() => { this.showFieldDropdown = false; }, 200); 
    }
    handleFieldSearch(e) { 
        this.fieldSearchKey = e.target.value; 
        this.showFieldDropdown = true;
    }

    eventOptions = [ 
        { label: 'Record Created', value: 'Record Creation' }, 
        { label: 'Record Updated', value: 'Record Update' },
        { label: 'Record Deleted', value: 'Record Deletion' }
    ];

    get triggerEventOptions() {
        const options = [
            { label: 'Record Created', value: 'Record Creation' }, 
            { label: 'Record Updated', value: 'Record Update' },
            { label: 'Record Deleted', value: 'Record Deletion' }
        ];
        if (this.isGoogleDrive) {
            options.push({ label: 'New or Updated File on Record', value: 'New or Updated File on Record' });
        }
        return options;
    }

    conditionRequirementOptions = [
        { label: 'None', value: 'None' },
        { label: 'All conditions are met (AND)', value: 'AND' },
        { label: 'Any condition is met (OR)', value: 'OR' }
    ];

    connectedCallback() {
        this.fetchData();
        this.loadObjects();
        this.loadFields();
        window.addEventListener('message', this.handleOAuthMessage.bind(this));
    }

    renderedCallback() {
        const flowContainer = this.template.querySelector('.builder-flow-container');
        if (flowContainer) {
            flowContainer.style.transform = `translate(${this.panX}px, ${this.panY}px)`;
        }
    }

    async loadObjects() {
        try {
            const rawObjects = await getAllObjects();
            this.objectOptions = [...rawObjects].sort((a, b) => a.label.localeCompare(b.label));
        } catch(error) {
            console.error('Error loading objects:', error);
            this.objectOptions = [
                { label: 'Lead', value: 'Lead' }, 
                { label: 'Opportunity', value: 'Opportunity' }, 
                { label: 'Contact', value: 'Contact' },
                { label: 'Account', value: 'Account' },
                { label: 'Case', value: 'Case' }
            ];
        }
    }

    async fetchData() {
        try {
            const [wfs, conns, logs, googleCalStatus] = await Promise.all([
                getWorkflows(),
                getConnections(),
                getExecutionLogs(),
                getGoogleCalendarConnectionStatus()
            ]);

            // Append Google Calendar connection if active
            let allConns = [...conns];
            if (googleCalStatus && googleCalStatus.Status__c === 'Connected') {
                allConns.push({
                    Id: googleCalStatus.Id,
                    Name: 'Google Calendar - ' + (googleCalStatus.Google_Email__c || 'Connected Account'),
                    Type__c: 'Google Calendar',
                    Status__c: 'Active',
                    Auth_Type__c: 'OAuth 2.0',
                    Account_Name__c: googleCalStatus.Name || 'Google User',
                    Account_Email__c: googleCalStatus.Google_Email__c || 'bhavya.s.aa73b9b64add@agentforce.com',
                    Workflows__r: []
                });
            }
            this.connections = allConns;

            this.workflows = wfs.map(wf => {
                const colors = this.getIconColors(wf.Object_Name__c);
                
                // Determine target app and action label dynamically
                let targetApp = 'Slack';
                let actionLabel = 'Send message';
                if (wf.Workflow_Steps__r && wf.Workflow_Steps__r.length > 0) {
                    const step = wf.Workflow_Steps__r[0];
                    const action = step.Action_Type__c;
                    if (action) {
                        if (action.startsWith('Slack')) {
                            targetApp = 'Slack';
                            if (action === 'Slack Message') actionLabel = 'Send channel message';
                            else if (action === 'Slack DM') actionLabel = 'Send Direct Message to User';
                            else if (action === 'Slack Invite') actionLabel = 'Invite User to Channel';
                        } else if (action.startsWith('Google Drive')) {
                            targetApp = 'Google Drive';
                            if (action === 'Google Drive Create Folder') actionLabel = 'Create Folder';
                            else if (action === 'Google Drive Upload File') actionLabel = 'Upload File';
                        } else if (action.startsWith('Google Calendar')) {
                            targetApp = 'Google Calendar';
                            actionLabel = 'Manage calendar';
                        } else if (action.startsWith('Gmail')) {
                            targetApp = 'Gmail';
                            actionLabel = 'Send email';
                        } else if (action.startsWith('QB')) {
                            targetApp = 'QuickBooks';
                            actionLabel = 'Create customer';
                        } else if (action.startsWith('Shopify')) {
                            targetApp = 'Shopify';
                            if (action === 'Shopify Create Customer') actionLabel = 'Create Customer';
                            else if (action === 'Shopify Create Product') actionLabel = 'Create Product';
                            else if (action === 'Shopify Create Order') actionLabel = 'Create Order';
                        } else if (action.startsWith('HubSpot')) {
                            targetApp = 'HubSpot';
                            actionLabel = 'Create contact';
                        } else if (action.startsWith('Jira')) {
                            targetApp = 'Jira';
                            actionLabel = 'Create issue';
                        }
                    }
                } else if (wf.Connection__r && wf.Connection__r.Type__c) {
                    targetApp = wf.Connection__r.Type__c;
                }

                const isSlack = targetApp === 'Slack';
                const isGoogleDrive = targetApp === 'Google Drive';
                const isGoogleCalendar = targetApp === 'Google Calendar';
                const isGmail = targetApp === 'Gmail';
                const isJira = targetApp === 'Jira';
                const isHubSpot = targetApp === 'HubSpot';
                const isQuickBooks = targetApp === 'QuickBooks';
                const isShopify = targetApp === 'Shopify';

                let appBadgeClass = 'badge-app-v2 ';
                if (isSlack) appBadgeClass += 'slack';
                else if (isGoogleDrive) appBadgeClass += 'googledrive';
                else if (isGoogleCalendar) appBadgeClass += 'googlecalendar';
                else if (isGmail) appBadgeClass += 'gmail';
                else if (isJira) appBadgeClass += 'jira';
                else if (isHubSpot) appBadgeClass += 'hubspot';
                else if (isQuickBooks) appBadgeClass += 'quickbooks';
                else if (isShopify) appBadgeClass += 'shopify';
                else appBadgeClass += 'default';

                return {
                    ...wf,
                    targetApp,
                    actionLabel,
                    isSlack,
                    isGoogleDrive,
                    isGoogleCalendar,
                    isGmail,
                    isJira,
                    isHubSpot,
                    isQuickBooks,
                    isShopify,
                    appBadgeClass,
                    iconName: this.getLightningIcon(wf.Object_Name__c),
                    iconBgStyle: `background: ${colors.bg}; color: ${colors.icon};`,
                    statusClass: wf.Status__c === 'Active' ? 'badge-status-v2 active' : 'badge-status-v2 draft',
                    statusDotClass: wf.Status__c === 'Active' ? 'dot active' : 'dot draft',
                    isActive: wf.Status__c === 'Active',
                    toggleStatusLabel: wf.Status__c === 'Active' ? 'Deactivate' : 'Activate'
                };
            });
            this.connections = allConns;
            const activeShopify = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
            if (activeShopify && !this.isShopifySyncOpen && !this.hasAutoOpenedShopify) {
                this.isShopifySyncOpen = true;
                this.hasAutoOpenedShopify = true;
            }
            this.logs = logs.map(log => {
                const triggerTypeStr = log.Workflow__r ? `${log.Workflow__r.Object_Name__c || ''} ${log.Workflow__r.Trigger_Type__c || ''}`.trim() : '';
                const displayTrigger = triggerTypeStr.replace('Record Creation', 'created').replace('Record Update', 'change').replace('Field Change', 'change');
                return {
                    ...log,
                    displayWorkflowName: log.Workflow__r ? log.Workflow__r.Name : 'Unknown',
                    displayTrigger: displayTrigger || 'Manual',
                    statusClass: log.Status__c === 'Success' ? 'log-status success' : (log.Status__c === 'Failed' ? 'log-status failed' : 'log-status pending'),
                    dotClass: log.Status__c === 'Success' ? 'log-dot success' : (log.Status__c === 'Failed' ? 'log-dot failed' : 'log-dot pending'),
                    displayStatus: (log.Status__c || '').toLowerCase()
                };
            });
        } catch (error) { console.error('Error fetching data', error); }
    }

    getLightningIcon(obj) {
        const icons = { Lead: 'utility:user', Opportunity: 'utility:currency', Case: 'utility:ticket' };
        return icons[obj] || 'utility:custom_apps';
    }

    getIconColors(obj) {
        const bgs = { 
            Lead: { bg: '#EFF6FF', icon: '#2563EB' }, 
            Opportunity: { bg: '#FEF3C7', icon: '#B45309' }, 
            Case: { bg: '#FEE2E2', icon: '#B91C1C' } 
        };
        return bgs[obj] || { bg: '#F3F4F6', icon: '#4B5563' };
    }

    handleNav(event) {
        this.currentPage = event.currentTarget.dataset.page;
        this.builderStep = this.currentPage === 'builder' ? 1 : 3;
        this.isAuthSuccess = false;
        this.activeStep = null;
        this.activeTab = 'setup';
        this.isChangingApp = false;
        
        // Reset workflow if going to builder for a NEW workflow
        if (this.currentPage === 'builder') {
            this.appSearchKey = '';
            this.workflow = {
                id: null,
                name: '',
                object: '',
                event: '',
                action: '',
                channel: '',
                message: '',
                conditionRequirement: 'None',
                conditions: [
                    { id: Date.now(), field: '', operator: 'equals', value: '' }
                ]
            };
            this.loadFields();
        }
        
        this.fetchData();
    }

    handleSelectTrigger() {
        this.activeStep = 'trigger';
        this.activeTab = 'setup';
        this.isChangingApp = false;
    }

    handleSelectAction() {
        this.activeStep = 'action';
        this.activeTab = 'setup';
        this.isChangingApp = false;
        this.fetchChannels();
    }

    handleSelectTab(event) {
        this.activeTab = event.currentTarget.dataset.tab;
        if (this.activeTab === 'configure') {
            this.syncTextarea();
        }
    }

    handleCloseConfig() {
        this.activeStep = null;
    }

    handleWorkflowChange(event) {
        this.workflow = { ...this.workflow, ...event.detail };
    }

    handleChildWorkflowChange(event) {
        this.workflow = { ...this.workflow, ...event.detail };
    }

    handleChildReconnect(event) {
        const type = event.detail.type;
        if (type === 'Slack') {
            this.handleSlackConnect();
        } else if (type === 'Google Drive') {
            this.handleGoogleDriveConnect();
        } else if (type === 'Jira') {
            this.handleJiraConnect();
        } else if (type === 'Shopify') {
            this.handleShopifyConnect();
        } else {
            this.addMockConnectionInline(type);
        }
    }

    handleContinue() {
        if (this.activeStep === 'trigger') {
            if (this.activeTab === 'setup') {
                this.activeTab = 'configure';
            } else if (this.activeTab === 'configure') {
                this.activeTab = 'test';
            } else {
                this.activeStep = 'action';
                this.activeTab = 'setup';
            }
        } else if (this.activeStep === 'action') {
            if (this.activeTab === 'setup') {
                this.activeTab = 'configure';
                this.syncTextarea();
            } else if (this.activeTab === 'configure') {
                this.activeTab = 'test';
            } else {
                this.activeStep = null;
            }
        }
    }

    handleAppChange() {
        this.isChangingApp = true;
    }

    async handleAppChangeSelect(event) {
        const platform = event.currentTarget.dataset.name;
        this.selectedApp = platform;
        this.isChangingApp = false;
        
        // Reset action configuration when app changes
        this.workflow = {
            ...this.workflow,
            action: '',
            channel: '',
            message: ''
        };

        if (platform === 'Shopify 2') {
            this.isAuthSuccess = true;
            if (this.activeStep === 'action') {
                this.workflow.actionApp = 'Shopify 2';
            } else {
                this.workflow.triggerApp = 'Shopify 2';
            }
            return;
        }

        if (platform === 'Google Calendar') {
            const status = await getGoogleCalendarConnectionStatus();
            if (status && status.Status__c === 'Connected') {
                this.isAuthSuccess = true;
                this.activeStep = 'action';
            } else {
                this.isAuthSuccess = false;
                this.handleGoogleCalendarConnect();
            }
            return;
        }

        const existingConn = this.connections.find(c => c.Type__c === platform && c.Status__c === 'Active');
        if (existingConn) {
            this.isAuthSuccess = true;
            this.fetchChannels();
            if (platform === 'Google Drive') {
                this.workflow.event = 'New or Updated File on Record';
                this.activeStep = 'trigger';
            } else {
                this.activeStep = 'trigger';
            }
        } else {
            this.isAuthSuccess = false;
            if (platform === 'Slack') {
                this.handleSlackConnect();
            } else if (platform === 'Google Drive') {
                this.handleGoogleDriveConnect();
            } else if (platform === 'Jira') {
                this.handleJiraConnect();
            } else if (platform === 'Shopify') {
                this.handleShopifyConnect();
            } else {
                this.addMockConnectionInline(platform);
            }
        }
    }

    handleActionChange(event) {
        this.workflow = { 
            ...this.workflow, 
            action: event.detail.value,
            channel: '',
            message: '' 
        };
        this.fetchChannels();
    }

    async addMockConnectionInline(platform) {
        try {
            let name = '';
            let email = '';
            
            if (platform === 'Gmail') {
                name = 'Google Workspace';
                email = 'bhavya.shah9499@gmail.com';
            } else if (platform === 'HubSpot') {
                name = 'HubSpot Portal';
                email = 'hubspot-admin@syncforce.com';
            } else if (platform === 'Jira') {
                name = 'Atlassian Cloud';
                email = 'jira.dev@syncforce.com';
            } else if (platform === 'QuickBooks') {
                name = 'QuickBooks Sandbox';
                email = 'accounting@syncforce.com';
            } else if (platform === 'Webhook') {
                name = 'Custom Endpoint';
                email = 'webhook-receiver@syncforce.com';
            }
            
            this.dispatchEvent(new ShowToastEvent({
                title: 'Connecting Platform',
                message: `Connecting your ${platform} account...`,
                variant: 'info'
            }));
            
            await createMockConnection({ type: platform, name: name, email: email });
            
            this.dispatchEvent(new ShowToastEvent({
                title: 'Success',
                message: `${platform} connected successfully!`,
                variant: 'success'
            }));
            
            await this.fetchData();
            this.isAuthSuccess = true;
            this.fetchChannels();
        } catch (error) {
            console.error('Error adding mock connection', error);
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error',
                message: `Failed to connect ${platform}`,
                variant: 'error'
            }));
        }
    }

    handleAppSearchChange(event) {
        this.appSearchKey = event.target.value;
    }

    handleAppSearchKeyDown(event) {
        if (event.key === 'Enter') {
            const apps = this.filteredApps;
            if (apps.length > 0) {
                const targetApp = apps[0].name;
                this.selectedApp = targetApp;
                const existingConn = this.connections.find(c => c.Type__c === this.selectedApp && c.Status__c === 'Active');
                if (existingConn) {
                    this.builderStep = 3;
                    this.isAuthSuccess = true;
                    this.fetchChannels();
                    if (this.selectedApp === 'Google Drive') {
                        this.workflow.event = 'New or Updated File on Record';
                        this.activeStep = 'trigger';
                    } else if (this.selectedApp === 'Google Calendar') {
                        this.activeStep = 'action';
                    } else {
                        this.activeStep = 'trigger';
                    }
                } else {
                    this.nextStep();
                }
            }
        }
    }

    get filteredApps() {
        const search = (this.appSearchKey || '').toLowerCase().trim();
        if (!search) {
            return this.availableApps;
        }
        return this.availableApps.filter(app => 
            app.name.toLowerCase().includes(search)
        );
    }

    async handleAppSelect(event) {
        this.selectedApp = event.currentTarget.dataset.name;

        if (this.selectedApp === 'Shopify 2') {
            this.isAuthSuccess = true;
            if (this.builderStep === 1) {
                this.builderStep = 3;
                this.activeStep = 'trigger';
                this.workflow.triggerApp = 'Shopify 2';
            } else if (this.builderStep === 2) {
                this.builderStep = 3;
                this.activeStep = 'action';
                this.workflow.actionApp = 'Shopify 2';
            }
            return;
        }

        if (this.selectedApp === 'Shopify') {
            const existingShopify = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
            if (existingShopify) {
                this.isShopifySyncOpen = true;
                return;
            }

            this.handleShopifyConnect();
            return;
        }

        if (this.selectedApp === 'Google Calendar') {
            const status = await getGoogleCalendarConnectionStatus();
            if (status && status.Status__c === 'Connected') {
                this.builderStep = 3;
                this.isAuthSuccess = true;
                this.activeStep = 'action';
            } else {
                this.isAuthSuccess = false;
                this.nextStep();
            }
            return;
        }
        const existingConn = this.connections.find(c => c.Type__c === this.selectedApp && c.Status__c === 'Active');
        if (existingConn) {
            this.builderStep = 3;
            this.isAuthSuccess = true;
            this.fetchChannels();
            if (this.selectedApp === 'Google Drive') {
                this.workflow.event = 'New or Updated File on Record';
                this.activeStep = 'trigger';
            } else {
                this.activeStep = 'trigger';
            }
        } else {
            this.nextStep();
        }
    }

    handleShopifySyncClose() {
        this.isShopifySyncOpen = false;
        this.currentPage = 'workflows';
    }

    handleShopifySyncSaved() {
        this.isShopifySyncOpen = false;
        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Shopify sync configuration saved and activated.', variant: 'success' }));
        this.fetchData();
        this.currentPage = 'workflows';
    }

    // Shopify 2 Mock Methods
    @track _shopify2LocalDisconnected = false;
    @track _shopify2LocalConnected = false;
    @track _shopify2LocalConnectedName = '';

    get activeShopify2Connection() { 
        return this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active'); 
    }
    get hasShopify2Connection() { 
        if (this._shopify2LocalDisconnected) return false;
        if (this._shopify2LocalConnected) return true;
        return !!this.activeShopify2Connection; 
    }
    get shopify2StoreName() { 
        if (this._shopify2LocalConnectedName) return this._shopify2LocalConnectedName;
        return this.activeShopify2Connection ? this.activeShopify2Connection.Name : ''; 
    }

    shopify2InputName = '';
    handleShopify2InputChange(event) {
        this.shopify2InputName = event.target.value;
    }

    async handleShopify2Connect() {
        if (!this.shopify2InputName) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Please enter a store name.', variant: 'error' }));
            return;
        }
        
        try {
            let storeUrl = this.shopify2InputName.trim();
            if (!storeUrl.endsWith('.myshopify.com')) {
                if (storeUrl.includes('.')) {
                    this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Please enter a valid .myshopify.com domain.', variant: 'error' }));
                    return;
                }
                storeUrl += '.myshopify.com';
            }

            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            const connectionId = null; 
            const rawUrl = await getShopifyAuthUrl({ connectionId: connectionId, storeUrl: storeUrl });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    const activeConn = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
                    if (activeConn) {
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Connected to Shopify successfully!', variant: 'success' }));
                        this._shopify2LocalDisconnected = false;
                        this._shopify2LocalConnected = false;
                        this._shopify2LocalConnectedName = '';
                    }
                }
            }, 1000);
        } catch (error) {
            console.error('Error initiating Shopify OAuth for Shopify 2:', error);
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to initiate Shopify authentication', variant: 'error' }));
        }
    }

    async handleShopify2Disconnect() {
        try {
            const activeConn = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
            if (activeConn) {
                await deleteConnection({ connectionId: activeConn.Id });
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Disconnected from Shopify successfully!', variant: 'success' }));
                await this.fetchData();
            }
            this._shopify2LocalDisconnected = true;
            this._shopify2LocalConnected = false;
            this._shopify2LocalConnectedName = '';
            this.shopify2InputName = '';
        } catch (error) {
            console.error('Error disconnecting Shopify 2:', error);
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to disconnect: ' + (error.body?.message || error.message), variant: 'error' }));
        }
    }

    async handleShopifyDisconnect() {
        const activeConn = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
        if (!activeConn) {
            this.isShopifySyncOpen = false;
            return;
        }

        try {
            await deleteConnection({ connectionId: activeConn.Id });
            this.isShopifySyncOpen = false;
            this.isAuthSuccess = false;
            this.dispatchEvent(new ShowToastEvent({ title: 'Disconnected', message: 'Shopify account disconnected successfully.', variant: 'success' }));
            await this.fetchData();
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to disconnect Shopify: ' + (error.body ? error.body.message : error.message || error), variant: 'error' }));
        }
    }

    nextStep() {
        if (this.builderStep < 3) {
            if (this.builderStep === 2 && this.selectedApp === 'Shopify') {
                this.isShopifySyncOpen = true;
                return;
            }
            this.builderStep++;
            if (this.builderStep === 3) {
                this.fetchChannels();
                if (this.selectedApp === 'Google Drive') {
                    this.workflow.event = 'New or Updated File on Record';
                    this.activeStep = 'trigger';
                } else if (this.selectedApp === 'Google Calendar') {
                    this.activeStep = 'action';
                } else {
                    this.activeStep = 'trigger';
                }
            }
        }
    }
    prevStep() { if (this.builderStep > 1) this.builderStep--; }

    toggleTrigger() { this.isTriggerExpanded = !this.isTriggerExpanded; }
    toggleAction() { this.isActionExpanded = !this.isActionExpanded; }
    toggleMapping() { this.isMappingExpanded = !this.isMappingExpanded; }


    // Builder Actions
    // Searchable Combobox for Object
    get filteredObjects() {
        if (!this.objectOptions) return [];
        const search = (this.objectSearchInput || '').toLowerCase();
        return this.objectOptions.filter(opt => 
            (opt.label && opt.label.toLowerCase().includes(search)) || 
            (opt.value && opt.value.toLowerCase().includes(search))
        );
    }

    get displayObjectValue() {
        if (this.isObjectFocused) {
            return this.objectSearchInput;
        }
        if (!this.workflow.object) return '';
        const match = this.objectOptions.find(opt => opt.value === this.workflow.object);
        return match ? match.label : this.workflow.object;
    }

    toggleObjectDropdown() {
        this.isObjectFocused = true;
        const match = this.objectOptions.find(opt => opt.value === this.workflow.object);
        this.objectSearchInput = match ? match.label : '';
        this.showObjectDropdown = true;
    }

    handleObjectSearch(e) {
        this.objectSearchInput = e.target.value;
    }

    handleObjectBlur() {
        setTimeout(() => {
            this.showObjectDropdown = false;
            this.isObjectFocused = false;
            this.objectSearchInput = '';
        }, 300);
    }

    handleObjectSelect(e) {
        const val = e.currentTarget.dataset.value;
        this.workflow = {
            ...this.workflow,
            object: val,
            conditions: [
                { id: Date.now(), field: '', operator: 'equals', value: '' }
            ]
        };
        this.showObjectDropdown = false;
        this.isObjectFocused = false;
        this.objectSearchInput = '';
        this.loadFields();
    }

    // Searchable Combobox for Entry Condition Fields
    toggleConditionFieldDropdown(e) {
        const index = e.target.dataset.index;
        let newConditions = [...this.workflow.conditions];
        if (newConditions[index]) {
            const cond = newConditions[index];
            const fieldMeta = this.objectFields.find(f => f.value === cond.field);
            cond.searchKey = fieldMeta ? fieldMeta.label : '';
            cond.isFocused = true;
            cond.showDropdown = true;
            this.workflow.conditions = newConditions;
        }
    }

    handleConditionFieldSearch(e) {
        const index = e.target.dataset.index;
        let newConditions = [...this.workflow.conditions];
        if (newConditions[index]) {
            newConditions[index].searchKey = e.target.value;
            newConditions[index].showDropdown = true;
            this.workflow.conditions = newConditions;
        }
    }

    handleConditionFieldBlur(e) {
        const index = e.target.dataset.index;
        setTimeout(() => {
            let newConditions = [...this.workflow.conditions];
            if (newConditions[index]) {
                newConditions[index].showDropdown = false;
                newConditions[index].isFocused = false;
                newConditions[index].searchKey = '';
                this.workflow.conditions = newConditions;
            }
        }, 300);
    }

    handleConditionFieldSelect(e) {
        const index = e.currentTarget.dataset.index;
        const val = e.currentTarget.dataset.value;
        let newConditions = [...this.workflow.conditions];
        if (newConditions[index]) {
            newConditions[index] = {
                ...newConditions[index],
                field: val,
                value: '',
                searchKey: '',
                isFocused: false,
                showDropdown: false
            };
            this.workflow.conditions = newConditions;
        }
    }
    handleEventChange(e) { this.workflow.event = e.detail.value; }
    handleNameChange(e) { this.workflow.name = e.target.value; }
    handleChannelChange(e) { this.workflow.channel = e.detail.value; }

    // Cursor tracking for insertion
    lastSelectionStart = 0;

    handleCursorSave(e) {
        this.lastSelectionStart = e.target.selectionStart;
    }

    handleFieldPillClick(event) {
        const val = event.currentTarget.dataset.value;
        const msg = this.workflow.message || '';
        
        // Insert at last cursor position
        const before = msg.substring(0, this.lastSelectionStart);
        const after = msg.substring(this.lastSelectionStart);
        
        this.workflow.message = before + val + after;

        // Manually update textarea value to ensure UI sync for standard elements
        const textarea = this.template.querySelector('.template-area');
        if (textarea) {
            textarea.value = this.workflow.message;
            // Refocus and set cursor after the inserted field
            const newPos = this.lastSelectionStart + val.length;
            textarea.focus();
            setTimeout(() => {
                textarea.setSelectionRange(newPos, newPos);
                this.lastSelectionStart = newPos;
            }, 0);
        }
        
        // Hide dropdown if it was open
        this.showFieldDropdown = false;
        this.fieldSearchKey = '';
    }

    handleMessageChange(e) { 
        this.workflow.message = e.target.value !== undefined ? e.target.value : e.detail.value; 
        this.lastSelectionStart = e.target.selectionStart || 0;
    }

    handleConditionChange(e) {
        const index = e.target.dataset.index;
        const name = e.target.dataset.name;
        const val = e.detail.value;
        
        let newConditions = [...this.workflow.conditions];
        newConditions[index] = { ...newConditions[index], [name]: val };
        
        if (name === 'field') {
            newConditions[index].value = '';
        }
        this.workflow.conditions = newConditions;
    }

    addCondition() {
        this.workflow.conditions = [...this.workflow.conditions, { id: Date.now(), field: '', operator: 'equals', value: '' }];
    }

    removeCondition(e) {
        const id = e.currentTarget.dataset.id;
        if (this.workflow.conditions.length > 1) {
            this.workflow.conditions = this.workflow.conditions.filter(c => c.id !== parseInt(id));
        }
    }

    handleRequirementChange(e) {
        this.workflow.conditionRequirement = e.detail.value;
    }

    get conditionRequirementOptions() {
        return [
            { label: 'None', value: 'None' },
            { label: 'All conditions are met (AND)', value: 'AND' },
            { label: 'Any condition is met (OR)', value: 'OR' }
        ];
    }

    get isConditionEnabled() {
        return this.workflow.object && this.workflow.conditionRequirement !== 'None';
    }

    get isObjectDisabled() {
        return !this.workflow.object;
    }

    get isObjectSelected() {
        return !!this.workflow.object;
    }

    // Dynamic field check for each row
    get processedConditions() {
        if (!this.workflow || !this.workflow.conditions) return [];
        return this.workflow.conditions.map((cond, index) => {
            const fieldMeta = this.objectFields.find(f => f.value === cond.field);
            
            // Determine displayed search value
            let displayVal = '';
            if (cond.isFocused) {
                displayVal = cond.searchKey || '';
            } else {
                displayVal = fieldMeta ? fieldMeta.label : (cond.field || '');
            }

            // Filter options
            const searchKey = (cond.searchKey || '').toLowerCase();
            const filtered = this.objectFields ? this.objectFields.filter(f => 
                (f.label && f.label.toLowerCase().includes(searchKey)) || 
                (f.value && f.value.toLowerCase().includes(searchKey))
            ) : [];

            return {
                ...cond,
                index: index,
                displayVal: displayVal,
                isFirst: index === 0,
                isPicklist: fieldMeta && fieldMeta.type === 'picklist',
                picklistValues: fieldMeta ? fieldMeta.picklistValues : [],
                showAndLabel: index > 0 && this.workflow.conditionRequirement === 'AND',
                filteredFields: filtered
            };
        });
    }

    async loadFields() {
        try {
            console.log('SyncForce: Loading fields for ' + this.workflow.object);
            this.objectFields = await getObjectFields({ objectName: this.workflow.object });
            console.log('SyncForce: Fields loaded:', this.objectFields.length);
        } catch (error) { console.error('Error loading fields', error); }
    }

    async handleActivate() {
        try {
            const conditionData = {
                requirement: this.workflow.conditionRequirement,
                conditions: this.workflow.conditions
            };

            await activateWorkflow({ 
                workflowId: this.workflow.id, 
                name: this.workflow.name,
                obj: this.workflow.object, 
                event: this.workflow.event, 
                action: this.workflow.action || 'Slack Message', 
                channel: this.workflow.channel, 
                msgTemplate: this.workflow.message,
                conditionJson: JSON.stringify(conditionData)
            });
            this.dispatchEvent(new ShowToastEvent({ 
                title: 'Success', 
                message: this.workflow.id ? 'Workflow Updated' : 'Workflow Activated', 
                variant: 'success' 
            }));
            this.currentPage = 'workflows';
            this.fetchData();
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: error.body.message, variant: 'error' }));
        }
    }

    async handleToggleStatus(event) {
        const wfId = event.currentTarget.dataset.id;
        try {
            await toggleWorkflowStatus({ workflowId: wfId });
            this.fetchData();
        } catch (error) {
            console.error('Error toggling status', error);
        }
    }

    async handleDeleteWorkflow(event) {
        const wfId = event.currentTarget.dataset.id;
        if (confirm('Are you sure you want to delete this workflow?')) {
            try {
                await deleteWorkflow({ workflowId: wfId });
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Workflow Deleted', variant: 'success' }));
                this.fetchData();
            } catch (error) {
                console.error('Error deleting workflow', error);
            }
        }
    }

    syncTextarea() {
        setTimeout(() => {
            const textarea = this.template.querySelector('.template-area');
            if (textarea) {
                textarea.value = this.workflow.message || '';
            }
        }, 100);
    }

    async handleEditWorkflow(event) {
        const wfId = event.currentTarget.dataset.id;
        try {
            const details = await getWorkflowDetails({ workflowId: wfId });
            this.workflow = {
                ...details,
                conditions: details.condition && details.condition.conditions ? details.condition.conditions : [
                    { id: Date.now(), field: '', operator: 'equals', value: '' }
                ],
                conditionRequirement: details.condition && details.condition.requirement ? details.condition.requirement : 'AND'
            };

            // Dynamically set selectedApp based on the loaded action type
            if (details.Trigger_App__c === 'Shopify' || details.Connection_Type__c === 'Shopify' || (details.Connection__r && details.Connection__r.Type__c === 'Shopify')) {
                this.selectedApp = 'Shopify';
                this.isShopifySyncOpen = true;
                return;
            }

            if (details.action) {
                if (details.action.startsWith('Slack')) {
                    this.selectedApp = 'Slack';
                } else if (details.action.startsWith('Google Drive')) {
                    this.selectedApp = 'Google Drive';
                } else if (details.action.startsWith('Gmail')) {
                    this.selectedApp = 'Gmail';
                } else if (details.action.startsWith('QB')) {
                    this.selectedApp = 'QuickBooks';
                } else if (details.action.startsWith('HubSpot')) {
                    this.selectedApp = 'HubSpot';
                } else if (details.action.startsWith('Jira')) {
                    this.selectedApp = 'Jira';
                }
            } else {
                this.selectedApp = 'Slack';
            }

            this.currentPage = 'builder';
            this.builderStep = 3; 
            this.isAuthSuccess = true;
            this.activeStep = 'trigger';
            this.activeTab = 'setup';
            this.loadFields();
            this.fetchChannels();
            this.syncTextarea();
        } catch (error) {
            console.error('Error getting details', error);
        }
    }

    async handleMockConnect() {
        await this.addMockConnectionInline(this.selectedApp);
    }

    handleConnectCurrentApp() {
        if (this.selectedApp === 'Slack') {
            this.handleSlackConnect();
        } else if (this.selectedApp === 'Google Drive') {
            this.handleGoogleDriveConnect();
        } else if (this.selectedApp === 'Google Calendar') {
            this.handleGoogleCalendarConnect();
        } else if (this.selectedApp === 'Jira') {
            this.handleJiraConnect();
        } else if (this.selectedApp === 'Shopify') {
            this.handleShopifyConnect();
        } else {
            this.handleMockConnect();
        }
    }

    handleShopifyConnect() {
        const existingShopify = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
        if (existingShopify) {
            this.isShopifySyncOpen = true;
            return;
        }
        this.shopifyStoreUrl = '';
        this.isShopifyLoginModalOpen = true;
    }

    handleOpenShopifySync() {
        this.isShopifySyncOpen = true;
    }

    handleShopifyUrlChange(event) {
        this.shopifyStoreUrl = event.target.value;
    }

    closeShopifyModal() {
        this.isShopifyLoginModalOpen = false;
        this.shopifyStoreUrl = '';
    }

    async submitShopifyLogin() {
        this.isShopifyLoginModalOpen = false;
        try {
            const storeUrl = this.shopifyStoreUrl.trim();
            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            if (this.isSwitchModalOpen) { this.closeModals(); }

            const connectionId = this.isSwitchModalOpen && this.selectedConn ? this.selectedConn.Id : null;
            const rawUrl = await getShopifyAuthUrl({ connectionId: connectionId, storeUrl: storeUrl });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    const activeConn = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
                    if (activeConn) {
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Connected to Shopify successfully!', variant: 'success' }));
                        this.isShopifySyncOpen = true;
                    }
                }
            }, 1000);
        } catch (error) {
            console.error('Error initiating Shopify OAuth:', error);
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to initiate Shopify authentication', variant: 'error' }));
        }
    }

    async handleJiraConnect() {
        try {
            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            if (this.isSwitchModalOpen) { this.closeModals(); }

            const connectionId = this.isSwitchModalOpen && this.selectedConn ? this.selectedConn.Id : null;
            const rawUrl = await getJiraAuthUrl({ connectionId: connectionId });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    const activeConn = this.connections.find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
                    if (activeConn && !this.isAuthSuccess) {
                        this.isAuthSuccess = true;
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Jira connected successfully!', variant: 'success' }));
                        setTimeout(() => { this.nextStep(); }, 1000);
                    }
                }
            }, 1000);
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Jira Auth failed', variant: 'error' }));
        }
    }

    async handleGoogleCalendarConnect() {
        try {
            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            if (this.isSwitchModalOpen) {
                this.closeModals();
            }

            const connectionId = this.isSwitchModalOpen && this.selectedConn ? this.selectedConn.Id : null;
            const rawUrl = await getGoogleCalendarAuthUrl({ connectionId: connectionId });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    // Check both connection sources
                    const activeConn = this.connections.find(c => c.Type__c === 'Google Calendar' && c.Status__c === 'Active');
                    if (activeConn && !this.isAuthSuccess) {
                        this.isAuthSuccess = true;
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Google Calendar connected successfully!', variant: 'success' }));
                        setTimeout(() => { this.nextStep(); }, 1000);
                    }
                }
            }, 1000);
        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Google Calendar Auth failed', variant: 'error' }));
        }
    }

    async handleGoogleDriveConnect() {
        try {
            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            if (this.isSwitchModalOpen) {
                this.closeModals();
            }

            const connectionId = this.isSwitchModalOpen && this.selectedConn ? this.selectedConn.Id : null;
            const rawUrl = await getGoogleDriveAuthUrl({ connectionId: connectionId });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    const activeConn = this.connections.find(c => c.Type__c === 'Google Drive' && c.Status__c === 'Active');
                    if (activeConn && !this.isAuthSuccess) {
                        this.isAuthSuccess = true;
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Google Drive connected successfully!', variant: 'success' }));
                        setTimeout(() => { this.nextStep(); }, 1000);
                    }
                }
            }, 1000);

        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Google Drive Auth failed', variant: 'error' }));
        }
    }

    handleSwitchConnect() {
        if (this.selectedConn) {
            if (this.selectedConn.Type__c === 'Slack') {
                this.handleSlackConnect();
            } else if (this.selectedConn.Type__c === 'Google Drive') {
                this.handleGoogleDriveConnect();
            } else if (this.selectedConn.Type__c === 'Google Calendar') {
                this.handleGoogleCalendarConnect();
            } else if (this.selectedConn.Type__c === 'Jira') {
                this.handleJiraConnect();
            } else if (this.selectedConn.Type__c === 'Shopify') {
                this.handleShopifyConnect();
            } else {
                this.addMockConnectionInline(this.selectedConn.Type__c);
                this.closeModals();
            }
        }
    }

    async handleDisconnectFromSwitch() {
        if (this.selectedConn) {
            try {
                await deleteConnection({ connectionId: this.selectedConn.Id });
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Connection removed', variant: 'success' }));
                this.closeModals();
                this.fetchData();
            } catch (error) {
                console.error('Error removing connection', error);
                this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to remove connection', variant: 'error' }));
            }
        }
    }

    async handleSlackConnect() {
        try {
            const authWindow = window.open('', 'SyncForceAuth', 'width=1024,height=800,resizable=yes,scrollbars=yes');
            if (this.isSwitchModalOpen) {
                this.closeModals();
            }

            // Determine if this is a Switch Account flow or Add Connection flow
            const connectionId = this.isSwitchModalOpen && this.selectedConn ? this.selectedConn.Id : null;
            const rawUrl = await getSlackAuthUrl({ connectionId: connectionId });
            const b64Url = btoa(rawUrl);
            const url = '/apex/SyncForceOAuthBridge?b64=' + b64Url;
            authWindow.location.href = url;
            
            // Fallback polling: If COOP headers block window.opener, postMessage will fail.
            // This interval checks if the popup was closed, then verifies the connection status.
            const checkWindow = setInterval(async () => {
                if (authWindow && authWindow.closed) {
                    clearInterval(checkWindow);
                    await this.fetchData();
                    const activeConn = this.connections.find(c => c.Type__c === 'Slack' && c.Status__c === 'Active');
                    if (activeConn && !this.isAuthSuccess) {
                        this.isAuthSuccess = true;
                        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Slack connected successfully!', variant: 'success' }));
                        setTimeout(() => { this.nextStep(); }, 1000);
                    }
                }
            }, 1000);

        } catch (error) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Auth failed', variant: 'error' }));
        }
    }

    async handleAddPlatform(event) {
        const platform = event.currentTarget.dataset.platform;
        this.isAddModalOpen = false;

        const existingConn = this.connections.find(c => c.Type__c === platform && c.Status__c === 'Active');
        if (existingConn && platform === 'Shopify') {
            this.selectedConn = existingConn;
            this.isSwitchModalOpen = true;
            return;
        }
        
        if (platform === 'Slack') {
            this.handleSlackConnect();
        } else if (platform === 'Google Drive') {
            this.handleGoogleDriveConnect();
        } else if (platform === 'Google Calendar') {
            this.handleGoogleCalendarConnect();
        } else {
            // Mock authentication for other platforms to demonstrate real-time capability!
            try {
                let name = '';
                let email = '';
                
                if (platform === 'Gmail') {
                    name = 'Google Workspace';
                    email = 'bhavya.shah9499@gmail.com';
                } else if (platform === 'HubSpot') {
                    name = 'HubSpot Portal';
                    email = 'hubspot-admin@syncforce.com';
                } else if (platform === 'Jira') {
                    name = 'Atlassian Cloud';
                    email = 'jira.dev@syncforce.com';
                } else if (platform === 'QuickBooks') {
                    name = 'QuickBooks Sandbox';
                    email = 'accounting@syncforce.com';
                } else if (platform === 'Webhook') {
                    name = 'Custom Endpoint';
                    email = 'webhook-receiver@syncforce.com';
                }
                
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Connecting Platform',
                    message: `Connecting your ${platform} account...`,
                    variant: 'info'
                }));
                
                await createMockConnection({ type: platform, name: name, email: email });
                
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Success',
                    message: `${platform} connected successfully!`,
                    variant: 'success'
                }));
                
                await this.fetchData();
            } catch (error) {
                console.error('Error adding mock connection', error);
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Error',
                    message: `Failed to connect ${platform}`,
                    variant: 'error'
                }));
            }
        }
    }

    async fetchChannels() {
        try {
            const app = this.selectedApp || 'Slack';
            if (app === 'Google Drive') {
                this.channelOptions = [
                    { label: 'Google Drive Root', value: 'root' }
                ];
            } else if (app === 'Gmail') {
                this.channelOptions = [
                    { label: 'sales-leads@syncforce.com', value: 'sales-leads@syncforce.com' },
                    { label: 'support@syncforce.com', value: 'support@syncforce.com' },
                    { label: 'billing@syncforce.com', value: 'billing@syncforce.com' }
                ];
            } else if (app === 'Jira') {
                this.channelOptions = [
                    { label: 'Sales Operations (SALES)', value: 'SALES' },
                    { label: 'Customer Support (SUPPORT)', value: 'SUPPORT' },
                    { label: 'Engineering Bug Tracker (BUG)', value: 'BUG' }
                ];
            } else if (app === 'HubSpot') {
                this.channelOptions = [
                    { label: 'All Leads', value: 'All Leads' },
                    { label: 'Newsletter Subscribers', value: 'Newsletter Subscribers' },
                    { label: 'Key Accounts', value: 'Key Accounts' }
                ];
            } else if (app === 'QuickBooks') {
                this.channelOptions = [
                    { label: 'Sales Income Account', value: 'Sales Income' },
                    { label: 'Undeposited Funds', value: 'Undeposited Funds' },
                    { label: 'Accounts Receivable', value: 'AR' }
                ];
            } else {
                this.channelOptions = [];
            }

            // If no channel is selected and we have options, pick the first one
            if (!this.workflow.channel && this.channelOptions.length > 0) {
                this.workflow.channel = this.channelOptions[0].value;
            } else if (this.workflow.channel) {
                // Force combobox to re-render the selected value by doing a quick toggle
                const temp = this.workflow.channel;
                this.workflow.channel = '';
                setTimeout(() => {
                    this.workflow.channel = temp;
                }, 50);
            }
        } catch (error) {
            console.error('Error fetching channels', error);
        }
    }

    async handleOAuthMessage(event) {
        if (event.data && event.data.status === 'Success') {
            const provider = event.data.provider || 'Slack';
            if (provider === 'Shopify') {
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Connected to Shopify successfully!', variant: 'success' }));
                await this.fetchData();
                this.isShopifySyncOpen = true;
                return;
            }
            this.isAuthSuccess = true;
            this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: `${provider} connected successfully!`, variant: 'success' }));
            await this.fetchData();
            // Auto advance to Step 3
            setTimeout(() => {
                this.nextStep();
            }, 1000);
        } else if (event.data && event.data.tokenResponse) {
            // Legacy Google Calendar flow via GoogleOAuthCallback page
            try {
                const tokenData = JSON.parse(event.data.tokenResponse);
                await saveGoogleCalendarConnection({
                    accessToken: tokenData.access_token,
                    refreshToken: tokenData.refresh_token || ''
                });
                this.isAuthSuccess = true;
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Google Calendar connected successfully!', variant: 'success' }));
                await this.fetchData();
                setTimeout(() => {
                    this.nextStep();
                }, 1000);
            } catch (error) {
                console.error('Error saving Google Calendar connection:', error);
            }
        }
    }

    handleCanvasMouseDown(e) {
        // Prevent panning when clicking buttons, inputs, dropdowns or custom comboboxes
        const targetTagName = e.target.tagName.toLowerCase();
        if (targetTagName === 'button' || 
            targetTagName === 'input' || 
            targetTagName === 'textarea' || 
            targetTagName === 'lightning-combobox' || 
            e.target.closest('button') || 
            e.target.closest('input') || 
            e.target.closest('.builder-plus-circle')) {
            return;
        }

        this.isPanning = true;
        this.startX = e.clientX - this.panX;
        this.startY = e.clientY - this.panY;

        const canvas = e.currentTarget;
        if (canvas) {
            canvas.style.cursor = 'grabbing';
        }
    }

    handleCanvasMouseMove(e) {
        if (!this.isPanning) return;

        this.panX = e.clientX - this.startX;
        this.panY = e.clientY - this.startY;

        const flowContainer = this.template.querySelector('.builder-flow-container');
        if (flowContainer) {
            flowContainer.style.transform = `translate(${this.panX}px, ${this.panY}px)`;
        }
    }

    handleCanvasMouseUp(e) {
        if (!this.isPanning) return;
        this.isPanning = false;

        const canvas = e.currentTarget;
        if (canvas) {
            canvas.style.cursor = 'grab';
        }
    }

    handleRecenter(e) {
        e.stopPropagation();
        this.panX = 0;
        this.panY = 0;
        const flowContainer = this.template.querySelector('.builder-flow-container');
        if (flowContainer) {
            flowContainer.style.transform = 'translate(0px, 0px)';
        }
    }

    handleShopifySyncClose() {
        this.isShopifySyncOpen = false;
    }

    async handleShopifySyncSaved(event) {
        this.isShopifySyncOpen = false;
        this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Shopify sync configuration saved and activated.', variant: 'success' }));
        await this.fetchData();
        this.currentPage = 'workflows';
    }

    async handleShopifyDisconnect() {
        try {
            const activeConn = this.connections.find(c => c.Type__c === 'Shopify' && c.Status__c === 'Active');
            if (activeConn) {
                await deleteConnection({ connectionId: activeConn.Id });
                this.dispatchEvent(new ShowToastEvent({ title: 'Success', message: 'Disconnected from Shopify successfully!', variant: 'success' }));
            }
            this.isShopifySyncOpen = false;
            await this.fetchData();
        } catch (error) {
            console.error('Error disconnecting Shopify:', error);
            this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: 'Failed to disconnect from Shopify: ' + (error.body?.message || error.message), variant: 'error' }));
        }
    }
}
