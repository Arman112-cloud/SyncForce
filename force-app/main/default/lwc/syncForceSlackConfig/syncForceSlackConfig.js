import { LightningElement, api, track } from 'lwc';
import getSlackChannels from '@salesforce/apex/SyncForceController.getSlackChannels';
import getSlackUsers from '@salesforce/apex/SyncForceController.getSlackUsers';

export default class SyncForceSlackConfig extends LightningElement {
    @api workflow;
    @api connections;
    @api objectFields;

    @track activeTab = 'setup';
    @track channelOptions = [];
    @track showFieldDropdown = false;
    @track fieldSearchKey = '';

    connectedCallback() {
        if (this.workflow && this.workflow.action) {
            this.fetchChannelsForAction(this.workflow.action);
        }
    }

    get isSlackInvite() { 
        return this.workflow && this.workflow.action === 'Slack Invite'; 
    }
    
    get isMessageMappingVisible() { 
        return !this.isSlackInvite; 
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
            { label: 'Send channel message', value: 'Slack Message' },
            { label: 'Send Direct Message to User', value: 'Slack DM' },
            { label: 'Invite User to Channel', value: 'Slack Invite' }
        ];
    }

    get channelLabel() {
        return this.workflow && this.workflow.action === 'Slack DM' ? 'USER' : 'CHANNEL';
    }

    get channelPlaceholder() {
        return this.workflow && this.workflow.action === 'Slack DM' ? 'Select a user' : 'Select a channel';
    }

    get actionAccountInitials() {
        const conn = this.connections.find(c => c.Type__c === 'Slack' && c.Status__c === 'Active');
        if (conn && conn.Account_Name__c) {
            return conn.Account_Name__c.substring(0, 2).toUpperCase();
        }
        return 'SW';
    }

    get actionAccountEmail() {
        const conn = this.connections.find(c => c.Type__c === 'Slack' && c.Status__c === 'Active');
        if (conn) {
            return conn.Account_Name__c || conn.Account_Email__c || 'Connected Account';
        }
        return 'SyncForce Workspace';
    }

    get isContinueDisabled() {
        if (this.activeTab === 'setup') {
            return !this.workflow || !this.workflow.action;
        }
        if (this.activeTab === 'configure') {
            return !this.workflow || !this.workflow.channel || !this.workflow.message;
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
            message: ''
        });
        this.fetchChannelsForAction(action);
    }

    handleChannelChange(event) {
        this.emitChange({
            channel: event.detail.value
        });
    }

    handleMessageChange(event) {
        const val = event.target.value !== undefined ? event.target.value : event.detail.value;
        this.emitChange({
            message: val
        });
        this.lastSelectionStart = event.target.selectionStart || 0;
    }

    async fetchChannelsForAction(action) {
        try {
            if (action === 'Slack Invite') {
                this.channelOptions = await getSlackChannels();
            } else if (action === 'Slack DM') {
                this.channelOptions = await getSlackUsers();
                if (!this.channelOptions || this.channelOptions.length === 0) {
                    this.channelOptions = [
                        { label: '@bhavya', value: 'USLACK01' },
                        { label: '@admin', value: 'USLACK02' },
                        { label: '@support', value: 'USLACK03' },
                        { label: '@marketing-lead', value: 'USLACK04' }
                    ];
                }
            } else {
                this.channelOptions = await getSlackChannels();
                if (!this.channelOptions || this.channelOptions.length === 0) {
                    this.channelOptions = [
                        { label: '#general', value: '#general' },
                        { label: '#random', value: '#random' },
                        { label: '#sales-alerts', value: '#sales-alerts' },
                        { label: '#engineering', value: '#engineering' }
                    ];
                }
            }

            if (this.workflow && !this.workflow.channel && this.channelOptions.length > 0) {
                this.emitChange({
                    channel: this.channelOptions[0].value
                });
            }
        } catch (error) {
            console.error('Error fetching Slack channels/users', error);
        }
    }

    handleSelectTab(event) {
        this.activeTab = event.currentTarget.dataset.tab;
        if (this.activeTab === 'configure') {
            this.syncTextarea();
        }
    }

    handleContinue() {
        if (this.activeTab === 'setup') {
            this.activeTab = 'configure';
            this.syncTextarea();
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
            detail: { type: 'Slack' }
        }));
    }

    // Cursor tracking and tag mapping
    lastSelectionStart = 0;

    handleCursorSave(event) {
        this.lastSelectionStart = event.target.selectionStart;
    }

    handleFieldPillClick(event) {
        const val = event.currentTarget.dataset.value;
        const msg = (this.workflow && this.workflow.message) || '';
        
        const before = msg.substring(0, this.lastSelectionStart);
        const after = msg.substring(this.lastSelectionStart);
        
        const updatedMsg = before + val + after;
        this.emitChange({
            message: updatedMsg
        });

        const textarea = this.template.querySelector('.template-area');
        if (textarea) {
            textarea.value = updatedMsg;
            const newPos = this.lastSelectionStart + val.length;
            textarea.focus();
            setTimeout(() => {
                textarea.setSelectionRange(newPos, newPos);
                this.lastSelectionStart = newPos;
            }, 0);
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

    get emailFieldOptions() {
        if (!this.objectFields) return [];
        return this.objectFields.map(f => ({
            label: `${f.label} (${f.value})`,
            value: f.value
        }));
    }

    syncTextarea() {
        setTimeout(() => {
            const textarea = this.template.querySelector('.template-area');
            if (textarea) {
                textarea.value = (this.workflow && this.workflow.message) || '';
            }
        }, 100);
    }
}