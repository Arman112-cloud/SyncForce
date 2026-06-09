import { LightningElement, api, track } from 'lwc';
import getJiraProjects from '@salesforce/apex/SyncForceController.getJiraProjects';

export default class SyncForceJiraConfig extends LightningElement {
    @api workflow;
    @api connections;
    @api objectFields;

    @track activeTab = 'setup';
    @track channelOptions = [];
    @track showFieldDropdown = false;
    @track fieldSearchKey = '';

    @track summaryVal = '';
    @track descriptionVal = '';

    activeInputField = 'summary'; // 'summary' or 'description'
    lastSelectionStart = 0;

    connectedCallback() {
        if (this.workflow) {
            // Parse summary and description from serialized message JSON if present
            if (this.workflow.message) {
                try {
                    const parsed = JSON.parse(this.workflow.message);
                    this.summaryVal = parsed.summary || '';
                    this.descriptionVal = parsed.description || '';
                } catch (e) {
                    // Fallback to plain text if not JSON
                    this.summaryVal = this.workflow.message;
                    this.descriptionVal = '';
                }
            }
            if (this.workflow.action) {
                this.fetchProjects();
            }
        }
    }

    get setupTabClass() { 
        return `config-tab ${this.activeTab === 'setup' ? 'active' : ''}`; 
    }
    get configureTabClass() { 
        return `config-tab ${this.activeTab === 'configure' ? 'active' : ''}`; 
    }
    get testTabClass() { 
        return `config-tab ${this.activeTab === 'test' ? 'active' : ''}`; 
    }

    get isSetupTab() { return this.activeTab === 'setup'; }
    get isConfigureTab() { return this.activeTab === 'configure'; }
    get isTestTab() { return this.activeTab === 'test'; }

    get actionOptions() {
        return [ 
            { label: 'Create Jira task/issue', value: 'Jira Issue' }
        ];
    }

    get actionAccountInitials() {
        const conn = this.connections.find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
        if (conn && conn.Account_Name__c) {
            return conn.Account_Name__c.substring(0, 2).toUpperCase();
        }
        return 'JI';
    }

    get actionAccountEmail() {
        const conn = this.connections.find(c => c.Type__c === 'Jira' && c.Status__c === 'Active');
        if (conn) {
            return conn.Account_Name__c || conn.Account_Email__c || 'Connected Account';
        }
        return 'SyncForce Jira Workspace';
    }

    get isContinueDisabled() {
        if (this.activeTab === 'setup') {
            return !this.workflow || !this.workflow.action;
        }
        if (this.activeTab === 'configure') {
            return !this.workflow || !this.workflow.channel || !this.summaryVal;
        }
        return false;
    }

    emitChange(changes) {
        this.dispatchEvent(new CustomEvent('workflowchange', {
            detail: changes
        }));
    }

    handleActionChange(event) {
        const action = event.detail.value;
        this.emitChange({
            action: action,
            channel: '',
            message: JSON.stringify({ summary: '', description: '' })
        });
        this.fetchProjects();
    }

    handleChannelChange(event) {
        this.emitChange({
            channel: event.detail.value
        });
    }

    handleSummaryChange(event) {
        this.summaryVal = event.target.value;
        this.serializeAndEmit();
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    handleDescriptionChange(event) {
        this.descriptionVal = event.target.value;
        this.serializeAndEmit();
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    serializeAndEmit() {
        const payload = JSON.stringify({
            summary: this.summaryVal,
            description: this.descriptionVal
        });
        this.emitChange({
            message: payload
        });
    }

    async fetchProjects() {
        try {
            this.channelOptions = await getJiraProjects();
            if (this.workflow && !this.workflow.channel && this.channelOptions.length > 0) {
                this.emitChange({
                    channel: this.channelOptions[0].value
                });
            }
        } catch (error) {
            console.error('Error fetching Jira projects', error);
        }
    }

    handleSelectTab(event) {
        this.activeTab = event.currentTarget.dataset.tab;
        if (this.activeTab === 'configure') {
            this.syncInputs();
        }
    }

    handleContinue() {
        if (this.activeTab === 'setup') {
            this.activeTab = 'configure';
            this.syncInputs();
        } else if (this.activeTab === 'configure') {
            this.activeTab = 'test';
        } else {
            this.handleClose();
        }
    }

    handleClose() {
        this.dispatchEvent(new CustomEvent('close'));
    }

    handleReconnect() {
        this.dispatchEvent(new CustomEvent('reconnect', {
            detail: { type: 'Jira' }
        }));
    }

    handleSummaryFocus(event) {
        this.activeInputField = 'summary';
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    handleSummaryBlur(event) {
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    handleDescriptionFocus(event) {
        this.activeInputField = 'description';
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    handleDescriptionBlur(event) {
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    handleFieldPillClick(event) {
        const val = event.currentTarget.dataset.value;
        
        if (this.activeInputField === 'summary') {
            const current = this.summaryVal || '';
            const before = current.substring(0, this.lastSelectionStart);
            const after = current.substring(this.lastSelectionStart);
            this.summaryVal = before + val + after;
            this.serializeAndEmit();

            const input = this.template.querySelector('.summary-template-input');
            if (input) {
                input.value = this.summaryVal;
                const newPos = this.lastSelectionStart + val.length;
                input.focus();
                setTimeout(() => {
                    input.setSelectionRange(newPos, newPos);
                    this.lastSelectionStart = newPos;
                }, 0);
            }
        } else {
            const current = this.descriptionVal || '';
            const before = current.substring(0, this.lastSelectionStart);
            const after = current.substring(this.lastSelectionStart);
            this.descriptionVal = before + val + after;
            this.serializeAndEmit();

            const textarea = this.template.querySelector('.description-template-textarea');
            if (textarea) {
                textarea.value = this.descriptionVal;
                const newPos = this.lastSelectionStart + val.length;
                textarea.focus();
                setTimeout(() => {
                    textarea.setSelectionRange(newPos, newPos);
                    this.lastSelectionStart = newPos;
                }, 0);
            }
        }
        
        this.showFieldDropdown = false;
        this.fieldSearchKey = '';
    }

    toggleFieldDropdown() { 
        this.showFieldDropdown = true; 
    }
    handleFieldBlur() { 
        setTimeout(() => { this.showFieldDropdown = false; }, 200); 
    }
    handleFieldSearch(event) { 
        this.fieldSearchKey = event.target.value; 
        this.showFieldDropdown = true;
    }

    get mappingFields() {
        const objName = (this.workflow && this.workflow.object) || 'Lead';
        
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

    get filteredFields() {
        const objName = (this.workflow && this.workflow.object) || 'Lead';
        const fields = this.objectFields && this.objectFields.length > 0 ? this.objectFields.map(f => {
            let icon = 'Aa';
            if (f.type === 'picklist') icon = '≡';
            if (f.type === 'phone') icon = '#';
            if (f.type === 'email') icon = '@';
            if (f.type === 'number' || f.type === 'currency') icon = '12';
            if (f.type === 'date' || f.type === 'datetime') icon = '📅';

            return {
                label: `${objName}.${f.label}`,
                value: `{{${objName}.${f.value}}}`,
                icon: icon,
                isPinned: this.mappingFields.some(p => p.value === `{{${objName}.${f.value}}}`)
            };
        }) : [];

        if (!this.fieldSearchKey) return fields;
        return fields.filter(f => f.label.toLowerCase().includes(this.fieldSearchKey.toLowerCase()));
    }

    syncInputs() {
        setTimeout(() => {
            const input = this.template.querySelector('.summary-template-input');
            if (input) {
                input.value = this.summaryVal || '';
            }
            const textarea = this.template.querySelector('.description-template-textarea');
            if (textarea) {
                textarea.value = this.descriptionVal || '';
            }
        }, 100);
    }
}
