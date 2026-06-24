import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getJiraProjects   from '@salesforce/apex/JiraService.getJiraProjects';
import getJiraIssueTypes from '@salesforce/apex/JiraService.getJiraIssueTypes';
import getJiraPriorities from '@salesforce/apex/JiraService.getJiraPriorities';
import getJiraAssignees  from '@salesforce/apex/JiraService.getJiraAssignees';
import createJiraIssue   from '@salesforce/apex/JiraService.createJiraIssue';
import runSyncNow        from '@salesforce/apex/JiraTaskSyncScheduler.runSyncNow';

export default class SyncForceJiraConfig extends LightningElement {
    @api workflow;
    @api connections;
    @api objectFields;

    @track activeTab       = 'setup';
    @track showFieldDropdown = false;
    @track fieldSearchKey  = '';

    // Form field values
    @track summaryVal      = '';
    @track descriptionVal  = '';
    @track selectedProject = '';
    @track selectedIssueType = '';
    @track selectedPriority  = '';
    @track selectedAssignee  = '';

    // Dropdown options (loaded from Jira API)
    @track projectOptions   = [];
    @track issueTypeOptions = [];
    @track priorityOptions  = [];
    @track assigneeOptions  = [];

    // Loading / error states
    @track isLoadingProjects   = false;
    @track isLoadingIssueTypes = false;
    @track isLoadingAssignees  = false;
    @track isCreating          = false;
    @track createSuccess       = false;
    @track createdIssueKey     = '';
    @track createdJiraUrl      = '';
    @track isSyncing           = false;

    activeInputField   = 'summary';
    lastSelectionStart = 0;

    connectedCallback() {
        if (this.workflow) {
            if (this.workflow.message) {
                try {
                    const parsed = JSON.parse(this.workflow.message);
                    this.summaryVal     = parsed.summary     || '';
                    this.descriptionVal = parsed.description || '';
                    this.selectedProject   = parsed.project   || '';
                    this.selectedIssueType = parsed.issueType || '';
                    this.selectedPriority  = parsed.priority  || '';
                    this.selectedAssignee  = parsed.assignee  || '';
                } catch (e) {
                    this.summaryVal = this.workflow.message;
                }
            }
            if (this.workflow.action) {
                this.loadProjects();
                this.loadPriorities();
            }
        }
    }

    // ─── Tab class getters ────────────────────────────────────────────────────
    get setupTabClass()     { return `config-tab ${this.activeTab === 'setup'     ? 'active' : ''}`; }
    get configureTabClass() { return `config-tab ${this.activeTab === 'configure' ? 'active' : ''}`; }
    get testTabClass()      { return `config-tab ${this.activeTab === 'test'      ? 'active' : ''}`; }
    get isSetupTab()        { return this.activeTab === 'setup'; }
    get isConfigureTab()    { return this.activeTab === 'configure'; }
    get isTestTab()         { return this.activeTab === 'test'; }

    // ─── Action options ───────────────────────────────────────────────────────
    get actionOptions() {
        return [{ label: 'Create Jira Issue', value: 'Jira Issue' }];
    }

    // ─── Account display ──────────────────────────────────────────────────────
    get actionAccountInitials() {
        const conn = (this.connections || []).find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
        return conn && conn.Account_Name__c ? conn.Account_Name__c.substring(0, 2).toUpperCase() : 'JI';
    }

    get actionAccountEmail() {
        const conn = (this.connections || []).find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
        return conn ? (conn.Account_Email__c || conn.Account_Name__c || 'Connected Account') : 'Connect Jira';
    }

    get actionAccountName() {
        const conn = (this.connections || []).find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
        return conn ? (conn.Account_Name__c || 'Atlassian Account') : 'Not Connected';
    }

    // ─── Disabled states ──────────────────────────────────────────────────────
    get isContinueDisabled() {
        if (this.activeTab === 'setup')     return !this.workflow || !this.workflow.action;
        if (this.activeTab === 'configure') return !this.selectedProject || !this.selectedIssueType || !this.summaryVal;
        return false;
    }

    get isProjectSelected() { return !!this.selectedProject; }
    get hasAssignees()      { return this.assigneeOptions.length > 0; }

    // ─── API Loaders ──────────────────────────────────────────────────────────
    async loadProjects() {
        this.isLoadingProjects = true;
        try {
            const raw = await getJiraProjects();
            this.projectOptions = raw;
        } catch (err) {
            this.showError('Could not load Jira projects: ' + (err.body?.message || err.message));
        } finally {
            this.isLoadingProjects = false;
        }
    }

    async loadIssueTypes(projectKey) {
        this.isLoadingIssueTypes = true;
        this.issueTypeOptions = [];
        try {
            const raw = await getJiraIssueTypes({ projectKey });
            this.issueTypeOptions = raw;
        } catch (err) {
            this.showError('Could not load issue types.');
        } finally {
            this.isLoadingIssueTypes = false;
        }
    }

    async loadPriorities() {
        try {
            const raw = await getJiraPriorities();
            this.priorityOptions = raw;
        } catch (err) {
            // fallback defaults already handled in Apex
        }
    }

    async loadAssignees(projectKey) {
        this.isLoadingAssignees = true;
        this.assigneeOptions = [];
        try {
            const raw = await getJiraAssignees({ projectKey });
            this.assigneeOptions = raw;
        } catch (err) {
            // silently ignore — assignee is optional
        } finally {
            this.isLoadingAssignees = false;
        }
    }

    // ─── Handlers ─────────────────────────────────────────────────────────────
    emitChange(changes) {
        this.dispatchEvent(new CustomEvent('workflowchange', { detail: changes }));
    }

    handleActionChange(event) {
        const action = event.detail.value;
        this.emitChange({ action, channel: '', message: JSON.stringify({ summary: '', description: '' }) });
        this.loadProjects();
        this.loadPriorities();
    }

    handleProjectChange(event) {
        this.selectedProject = event.detail.value;
        this.selectedIssueType = '';
        this.selectedAssignee  = '';
        this.emitChange({ channel: this.selectedProject });
        this.loadIssueTypes(this.selectedProject);
        this.loadAssignees(this.selectedProject);
    }

    handleIssueTypeChange(event) {
        this.selectedIssueType = event.detail.value;
        this.serializeAndEmit();
    }

    handlePriorityChange(event) {
        this.selectedPriority = event.detail.value;
        this.serializeAndEmit();
    }

    handleAssigneeChange(event) {
        this.selectedAssignee = event.detail.value;
        this.serializeAndEmit();
    }

    handleSummaryChange(event) {
        this.summaryVal = event.target.value;
        this.lastSelectionStart = event.target.selectionStart || 0;
        this.serializeAndEmit();
    }

    handleDescriptionChange(event) {
        this.descriptionVal = event.target.value;
        this.lastSelectionStart = event.target.selectionStart || 0;
        this.serializeAndEmit();
    }

    serializeAndEmit() {
        this.emitChange({
            message: JSON.stringify({
                summary:     this.summaryVal,
                description: this.descriptionVal,
                project:     this.selectedProject,
                issueType:   this.selectedIssueType,
                priority:    this.selectedPriority,
                assignee:    this.selectedAssignee
            })
        });
    }

    handleSummaryFocus(event)      { this.activeInputField = 'summary';     this.lastSelectionStart = event.target.selectionStart || 0; }
    handleSummaryBlur(event)       { this.lastSelectionStart = event.target.selectionStart || 0; }
    handleDescriptionFocus(event)  { this.activeInputField = 'description'; this.lastSelectionStart = event.target.selectionStart || 0; }
    handleDescriptionBlur(event)   { this.lastSelectionStart = event.target.selectionStart || 0; }

    handleFieldPillClick(event) {
        const val = event.currentTarget.dataset.value;
        if (this.activeInputField === 'summary') {
            const cur = this.summaryVal || '';
            this.summaryVal = cur.substring(0, this.lastSelectionStart) + val + cur.substring(this.lastSelectionStart);
            const input = this.template.querySelector('.summary-template-input');
            if (input) { input.value = this.summaryVal; }
        } else {
            const cur = this.descriptionVal || '';
            this.descriptionVal = cur.substring(0, this.lastSelectionStart) + val + cur.substring(this.lastSelectionStart);
            const ta = this.template.querySelector('.description-template-textarea');
            if (ta) { ta.value = this.descriptionVal; }
        }
        this.serializeAndEmit();
        this.showFieldDropdown = false;
        this.fieldSearchKey = '';
    }

    toggleFieldDropdown() { this.showFieldDropdown = true; }
    handleFieldBlur()     { setTimeout(() => { this.showFieldDropdown = false; }, 200); }
    handleFieldSearch(event) { this.fieldSearchKey = event.target.value; this.showFieldDropdown = true; }

    handleSelectTab(event) {
        this.activeTab = event.currentTarget.dataset.tab;
        if (this.activeTab === 'configure') { this.syncInputs(); }
    }

    handleContinue() {
        if (this.activeTab === 'setup')     { this.activeTab = 'configure'; this.syncInputs(); }
        else if (this.activeTab === 'configure') { this.activeTab = 'test'; }
        else { this.handleClose(); }
    }

    handleClose()     { this.dispatchEvent(new CustomEvent('close')); }
    handleReconnect() { this.dispatchEvent(new CustomEvent('reconnect', { detail: { type: 'Jira' } })); }

    // ─── Create Issue (Test Tab) ──────────────────────────────────────────────
    async handleCreateTestIssue() {
        if (!this.selectedProject || !this.selectedIssueType || !this.summaryVal) {
            this.showError('Please fill in Project, Issue Type, and Summary before creating a test issue.');
            return;
        }
        this.isCreating    = true;
        this.createSuccess = false;
        try {
            const result = await createJiraIssue({
                projectKey:       this.selectedProject,
                issueType:        this.selectedIssueType,
                summary:          this.summaryVal,
                description:      this.descriptionVal,
                priority:         this.selectedPriority,
                assigneeAccountId: this.selectedAssignee,
                sfRecordId:       null
            });
            this.createdIssueKey = result.issueKey;
            this.createdJiraUrl  = result.jiraUrl;
            this.createSuccess   = true;
            this.dispatchEvent(new ShowToastEvent({
                title: 'Jira Issue Created!',
                message: `Issue ${result.issueKey} created in Jira and saved in Salesforce.`,
                variant: 'success'
            }));
        } catch (err) {
            this.showError('Create failed: ' + (err.body?.message || err.message));
        } finally {
            this.isCreating = false;
        }
    }

    async handleForceSync() {
        this.isSyncing = true;
        try {
            await runSyncNow();
            this.dispatchEvent(new ShowToastEvent({
                title: 'Sync Queued',
                message: 'Jira and Salesforce task synchronization is running in the background.',
                variant: 'success'
            }));
        } catch (err) {
            this.showError('Sync failed: ' + (err.body?.message || err.message));
        } finally {
            this.isSyncing = false;
        }
    }

    showError(msg) {
        this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: msg, variant: 'error' }));
    }

    syncInputs() {
        setTimeout(() => {
            const input = this.template.querySelector('.summary-template-input');
            if (input) input.value = this.summaryVal || '';
            const ta = this.template.querySelector('.description-template-textarea');
            if (ta) ta.value = this.descriptionVal || '';
        }, 100);
    }

    // ─── SF field mapping pills ───────────────────────────────────────────────
    get mappingFields() {
        const objName = (this.workflow && this.workflow.object) || 'Lead';
        if (this.objectFields && this.objectFields.length > 0) {
            return this.objectFields.slice(0, 8).map(f => {
                let icon = 'Aa';
                if (f.type === 'picklist') icon = '≡';
                else if (f.type === 'phone') icon = '#';
                else if (f.type === 'email') icon = '@';
                else if (f.type === 'number' || f.type === 'currency') icon = '12';
                else if (f.type === 'date' || f.type === 'datetime') icon = '📅';
                return { label: `${objName}.${f.label}`, value: `{{${objName}.${f.value}}}`, icon };
            });
        }
        return [
            { label: `${objName}.Name`,   value: `{{${objName}.Name}}`,   icon: 'Aa' },
            { label: `${objName}.Email`,  value: `{{${objName}.Email}}`,  icon: '@'  },
            { label: `${objName}.Status`, value: `{{${objName}.Status}}`, icon: '≡'  },
            { label: `${objName}.Phone`,  value: `{{${objName}.Phone}}`,  icon: '#'  }
        ];
    }

    get filteredFields() {
        const objName = (this.workflow && this.workflow.object) || 'Lead';
        const all = (this.objectFields || []).map(f => ({
            label: `${objName}.${f.label}`,
            value: `{{${objName}.${f.value}}}`,
            icon:  'Aa'
        }));
        if (!this.fieldSearchKey) return all;
        return all.filter(f => f.label.toLowerCase().includes(this.fieldSearchKey.toLowerCase()));
    }
}