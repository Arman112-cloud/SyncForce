import { LightningElement, api, track } from 'lwc';
import getGoogleDriveFolders from '@salesforce/apex/SyncForceController.getGoogleDriveFolders';

export default class SyncForceGoogleDriveConfig extends LightningElement {
    @api workflow;
    @api connections;
    @api objectFields;

    @track activeTab = 'setup';
    @track showFieldDropdown = false;
    @track fieldSearchKey = '';
    @track folderOptions = [
        { label: 'Root Folder', value: 'root' }
    ];

    connectedCallback() {
        this.loadFolders();
    }

    async loadFolders() {
        try {
            const folders = await getGoogleDriveFolders();
            if (folders && folders.length > 0) {
                this.folderOptions = [
                    { label: 'Root Folder', value: 'root' },
                    ...folders
                ];
            } else {
                this.folderOptions = [
                    { label: 'Root Folder', value: 'root' }
                ];
            }
        } catch (error) {
            console.error('Error fetching Google Drive folders', error);
            this.folderOptions = [
                { label: 'Root Folder', value: 'root' },
                { label: 'Mock Salesforce Uploads Folder', value: 'mock_folder_123' }
            ];
        }
    }

    get isGoogleDriveCreateFolder() {
        return this.workflow && this.workflow.action === 'Google Drive Create Folder';
    }

    get isGoogleDriveUploadFile() {
        return this.workflow && this.workflow.action === 'Google Drive Upload File';
    }

    get isMessageMappingVisible() {
        return this.isGoogleDriveCreateFolder;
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
            { label: 'Create Folder', value: 'Google Drive Create Folder' },
            { label: 'Upload File', value: 'Google Drive Upload File' }
        ];
    }

    get actionAccountInitials() {
        const conn = this.connections.find(c => c.Type__c === 'Google Drive' && c.Status__c === 'Active');
        if (conn && conn.Account_Name__c) {
            return conn.Account_Name__c.substring(0, 2).toUpperCase();
        }
        return 'GD';
    }

    get actionAccountEmail() {
        const conn = this.connections.find(c => c.Type__c === 'Google Drive' && c.Status__c === 'Active');
        if (conn) {
            return conn.Account_Name__c || conn.Account_Email__c || 'Connected Account';
        }
        return 'Google Drive Storage';
    }

    get isContinueDisabled() {
        if (this.activeTab === 'setup') {
            return !this.workflow || !this.workflow.action;
        }
        if (this.activeTab === 'configure') {
            if (this.isGoogleDriveCreateFolder) {
                return !this.workflow || !this.workflow.message;
            }
            if (this.isGoogleDriveUploadFile) {
                return !this.workflow || !this.workflow.channel;
            }
            return false;
        }
        return false;
    }

    emitChange(changes) {
        this.dispatchEvent(new CustomEvent('workflowchange', {
            detail: changes
        }));
    }

    handleActionChange(event) {
        this.emitChange({
            action: event.detail.value,
            channel: 'root', // Google Drive channel is root folder ID
            message: ''
        });
    }

    handleFolderChange(event) {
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
            detail: { type: 'Google Drive' }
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

    syncTextarea() {
        setTimeout(() => {
            const textarea = this.template.querySelector('.template-area');
            if (textarea) {
                textarea.value = (this.workflow && this.workflow.message) || '';
            }
        }, 100);
    }
}