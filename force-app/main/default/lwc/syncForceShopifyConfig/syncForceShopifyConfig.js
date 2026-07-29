import { LightningElement, api, track } from 'lwc';
import saveShopifySyncConfig from '@salesforce/apex/SyncForceController.saveShopifySyncConfig';
import getAllObjects from '@salesforce/apex/SyncForceController.getAllObjects';
import getObjectFields from '@salesforce/apex/SyncForceController.getObjectFields';

const SHOPIFY_FIELDS = {
    Customer: [
        { label: 'First Name', value: 'first_name' },
        { label: 'Last Name', value: 'last_name' },
        { label: 'Email *', value: 'email', required: true },
        { label: 'Phone', value: 'phone' },
        { label: 'City', value: 'default_address.city' },
        { label: 'Tags', value: 'tags' }
    ],
    Product: [
        { label: 'Title *', value: 'title', required: true },
        { label: 'Description', value: 'body_html' },
        { label: 'Vendor', value: 'vendor' },
        { label: 'Product Type', value: 'product_type' },
        { label: 'Tags', value: 'tags' }
    ],
    Order: [
        { label: 'Name *', value: 'name', required: true },
        { label: 'Email', value: 'email' },
        { label: 'Total Price', value: 'total_price' },
        { label: 'Financial Status', value: 'financial_status' },
        { label: 'Created At', value: 'created_at' }
    ]
};

let rowSeed = 1;

function nextId() {
    return String(rowSeed++);
}

export default class SyncForceShopifyConfig extends LightningElement {
    @api connections = [];
    @api workflows = [];

    @track objectRows = [];
    @track isSaving = false;
    @track saveSuccess = false;
    @track saveError = '';

    @track salesforceObjects = [];
    @track objectFieldsMap = {}; // Maps sfObject -> array of fields

    async connectedCallback() {
        try {
            const rawObjects = await getAllObjects();
            this.salesforceObjects = (rawObjects || [])
                .map((obj) => ({ label: obj.label, value: obj.value }))
                .sort((a, b) => a.label.localeCompare(b.label));
        } catch (error) {
            console.error('Error loading Salesforce objects:', error);
        }
        await this.initializeFromExistingConfig();
    }

    get activeConnection() {
        return (this.connections || []).find((conn) => conn.Type__c === 'Shopify' && conn.Status__c === 'Active');
    }

    get storeLabel() {
        const conn = this.activeConnection;
        return conn ? (conn.Account_Name__c || conn.Account_Email__c || 'Connected Shopify store') : 'Not connected';
    }

    get salesforceObjectOptions() {
        return this.salesforceObjects;
    }

    get shopifyObjectOptions() {
        return Object.keys(SHOPIFY_FIELDS).map((key) => ({ label: key, value: key }));
    }

    get isDoneDisabled() {
        if (this.isSaving || !this.activeConnection) {
            return true;
        }
        if (!this.objectRows.length) {
            return true;
        }
        const hasInvalid = this.objectRows.some(row => {
            if (!row.sfObject || !row.shopifyObject) {
                return true;
            }
            return row.hasUnmappedRequired;
        });
        return hasInvalid;
    }

    newFieldRowInstance(values = {}) {
        return {
            id: nextId(),
            sfField: values.sfField || '',
            shopifyField: values.shopifyField || ''
        };
    }

    newObjectRowInstance(values = {}) {
        const sfObject = values.sfObject || '';
        const shopifyObject = values.shopifyObject || '';
        const fields = (values.fieldMappings || []).length
            ? values.fieldMappings.map((item) => this.newFieldRowInstance(item))
            : [this.newFieldRowInstance()];

        const sfFieldOptions = this.objectFieldsMap[sfObject] || [];
        const shopifyFieldOptions = SHOPIFY_FIELDS[shopifyObject] || [];

        const row = {
            id: nextId(),
            sfObject,
            shopifyObject,
            showFields: Boolean(sfObject && shopifyObject),
            sfFieldOptions,
            shopifyFieldOptions,
            fields,
            unmappedSfFields: [],
            unmappedShopifyFields: [],
            hasUnmappedRequired: false
        };

        this.recalculateRequiredFields(row);
        return row;
    }

    async initializeFromExistingConfig() {
        const shopifyWorkflows = (this.workflows || []).filter(
            (wf) => wf.Connection__r && wf.Connection__r.Type__c === 'Shopify' && wf.Config_JSON__c
        );

        if (!shopifyWorkflows.length) {
            this.objectRows = [this.newObjectRowInstance()];
            return;
        }

        // Pre-fetch fields for all unique Salesforce objects mapped in existing config
        const uniqueSfObjects = [...new Set(shopifyWorkflows.map((wf) => wf.Object_Name__c).filter(Boolean))];
        await Promise.all(
            uniqueSfObjects.map(async (sfObj) => {
                if (!this.objectFieldsMap[sfObj]) {
                    try {
                        const fields = await getObjectFields({ objectName: sfObj });
                        this.objectFieldsMap[sfObj] = (fields || [])
                            .map((f) => ({ 
                                label: f.required ? `${f.label} *` : f.label, 
                                value: f.value,
                                required: f.required 
                            }))
                            .sort((a, b) => a.label.localeCompare(b.label));
                    } catch (error) {
                        console.error('Error fetching fields for ' + sfObj, error);
                        this.objectFieldsMap[sfObj] = [];
                    }
                }
            })
        );

        const uniqueRows = [];
        const seen = new Set();
        shopifyWorkflows.forEach((wf) => {
            const name = wf.Name || '';
            if (seen.has(name)) {
                return;
            }
            seen.add(name);

            // Handle name parsing
            const parts = name.includes('↔') ? name.split('↔') : (name.includes('<->') ? name.split('<->') : name.split('?'));
            const shopifyObject = parts.length > 1 ? parts[parts.length - 1].trim() : 'Customer';
            let fieldMappings = [];
            try {
                fieldMappings = JSON.parse(wf.Config_JSON__c || '[]');
            } catch (e) {
                fieldMappings = [];
            }

            uniqueRows.push(this.newObjectRowInstance({
                sfObject: wf.Object_Name__c || '',
                shopifyObject,
                fieldMappings
            }));
        });

        this.objectRows = uniqueRows.length ? uniqueRows : [this.newObjectRowInstance()];
    }

    addObjectRow() {
        this.objectRows = [...this.objectRows, this.newObjectRowInstance()];
    }

    removeObjectRow(event) {
        const rowId = event.currentTarget.dataset.row;
        const nextRows = this.objectRows.filter((row) => row.id !== rowId);
        this.objectRows = nextRows.length ? nextRows : [this.newObjectRowInstance()];
    }

    async handleObjectChange(event) {
        const rowId = event.currentTarget.dataset.row;
        const field = event.currentTarget.dataset.field;
        const value = event.target.value;

        if (field === 'sfObject' && value && !this.objectFieldsMap[value]) {
            try {
                const fields = await getObjectFields({ objectName: value });
                this.objectFieldsMap[value] = (fields || [])
                    .map((f) => ({ 
                        label: f.required ? `${f.label} *` : f.label, 
                        value: f.value,
                        required: f.required
                    }))
                    .sort((a, b) => a.label.localeCompare(b.label));
            } catch (error) {
                console.error('Error loading fields for ' + value, error);
                this.objectFieldsMap[value] = [];
            }
        }

        this.objectRows = this.objectRows.map((row) => {
            if (row.id !== rowId) {
                return row;
            }

            const nextRow = { ...row, [field]: value };
            nextRow.showFields = Boolean(nextRow.sfObject && nextRow.shopifyObject);
            nextRow.sfFieldOptions = this.objectFieldsMap[nextRow.sfObject] || [];
            nextRow.shopifyFieldOptions = SHOPIFY_FIELDS[nextRow.shopifyObject] || [];

            if (!nextRow.fields.length) {
                nextRow.fields = [this.newFieldRowInstance()];
            }
            this.recalculateRequiredFields(nextRow);
            return nextRow;
        });
    }

    recalculateRequiredFields(row) {
        const mappedSfFields = new Set(row.fields.map(m => m.sfField).filter(Boolean));
        const mappedShopifyFields = new Set(row.fields.map(m => m.shopifyField).filter(Boolean));

        const sfFieldOptions = this.objectFieldsMap[row.sfObject] || [];
        const shopifyFieldOptions = SHOPIFY_FIELDS[row.shopifyObject] || [];

        row.unmappedSfFields = sfFieldOptions
            .filter(f => f.required && !mappedSfFields.has(f.value))
            .map(f => ({ label: f.label.replace(' *', ''), value: f.value }));

        row.unmappedShopifyFields = shopifyFieldOptions
            .filter(f => f.required && !mappedShopifyFields.has(f.value))
            .map(f => ({ label: f.label.replace(' *', ''), value: f.value }));

        row.hasUnmappedRequired = row.unmappedSfFields.length > 0 || row.unmappedShopifyFields.length > 0;
    }

    addFieldRow(event) {
        const rowId = event.currentTarget.dataset.row;
        this.objectRows = this.objectRows.map((row) => {
            if (row.id !== rowId) {
                return row;
            }
            const nextRow = { ...row, fields: [...row.fields, this.newFieldRowInstance()] };
            this.recalculateRequiredFields(nextRow);
            return nextRow;
        });
    }

    removeFieldRow(event) {
        const rowId = event.currentTarget.dataset.row;
        const fieldRowId = event.currentTarget.dataset.frow;
        this.objectRows = this.objectRows.map((row) => {
            if (row.id !== rowId) {
                return row;
            }
            const fields = row.fields.filter((fieldRow) => fieldRow.id !== fieldRowId);
            const nextRow = { ...row, fields: fields.length ? fields : [this.newFieldRowInstance()] };
            this.recalculateRequiredFields(nextRow);
            return nextRow;
        });
    }

    handleFieldChange(event) {
        const rowId = event.currentTarget.dataset.row;
        const fieldRowId = event.currentTarget.dataset.frow;
        const field = event.currentTarget.dataset.field;
        const value = event.target.value;

        this.objectRows = this.objectRows.map((row) => {
            if (row.id !== rowId) {
                return row;
            }
            const nextRow = {
                ...row,
                fields: row.fields.map((fieldRow) => {
                    if (fieldRow.id !== fieldRowId) {
                        return fieldRow;
                    }
                    return { ...fieldRow, [field]: value };
                })
            };
            this.recalculateRequiredFields(nextRow);
            return nextRow;
        });
    }

    validatePayload(payload) {
        if (!payload.length) {
            throw new Error('Add at least one object mapping before starting sync.');
        }

        payload.forEach((row) => {
            if (!row.sfObject || !row.shopifyObject) {
                throw new Error('Select both Salesforce and Shopify objects for every mapping row.');
            }
            if (!row.fieldMappings.length) {
                throw new Error(`Add at least one field mapping for ${row.sfObject} and ${row.shopifyObject}.`);
            }

            const sfFields = new Set(row.fieldMappings.map((item) => item.sfField));
            const shopifyFields = new Set(row.fieldMappings.map((item) => item.shopifyField));

            // Dynamically validate Salesforce required fields
            const reqSfFields = (this.objectFieldsMap[row.sfObject] || []).filter(f => f.required);
            reqSfFields.forEach(f => {
                if (!sfFields.has(f.value)) {
                    throw new Error(`Salesforce required field "${f.label.replace(' *', '')}" is missing for ${row.sfObject}. Add a mapping for it before starting sync.`);
                }
            });

            // Dynamically validate Shopify required fields
            const reqShopifyFields = (SHOPIFY_FIELDS[row.shopifyObject] || []).filter(f => f.required);
            reqShopifyFields.forEach(f => {
                if (!shopifyFields.has(f.value)) {
                    throw new Error(`Shopify required field "${f.label.replace(' *', '')}" is missing for ${row.shopifyObject}. Add a mapping for it before starting sync.`);
                }
            });
        });
    }

    async handleDone() {
        this.isSaving = true;
        this.saveSuccess = false;
        this.saveError = '';

        const payload = this.objectRows
            .filter((row) => row.sfObject && row.shopifyObject)
            .map((row) => ({
                sfObject: row.sfObject,
                shopifyObject: row.shopifyObject,
                fieldMappings: row.fields
                    .filter((fieldRow) => fieldRow.sfField && fieldRow.shopifyField)
                    .map((fieldRow) => ({ sfField: fieldRow.sfField, shopifyField: fieldRow.shopifyField }))
            }));

        try {
            this.validatePayload(payload);
            await saveShopifySyncConfig({ configJson: JSON.stringify(payload) });
            this.saveSuccess = true;
            this.dispatchEvent(new CustomEvent('syncsaved', { detail: payload }));
        } catch (error) {
            this.saveError = error?.body?.message || error?.message || String(error);
        } finally {
            this.isSaving = false;
        }
    }

    handleDisconnect() {
        this.dispatchEvent(new CustomEvent('disconnect'));
    }

    handleClose() {
        this.dispatchEvent(new CustomEvent('close'));
    }
}
