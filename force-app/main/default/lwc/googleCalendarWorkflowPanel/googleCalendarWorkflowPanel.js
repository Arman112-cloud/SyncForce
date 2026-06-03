import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getConnectionStatus from '@salesforce/apex/GoogleCalendarController.getConnectionStatus';
import getGoogleAuthUrl from '@salesforce/apex/GoogleCalendarController.getGoogleAuthUrl';
import saveConnection from '@salesforce/apex/GoogleCalendarController.saveConnection';
import disconnectCalendar from '@salesforce/apex/GoogleCalendarController.disconnectCalendar';
import getCalendars from '@salesforce/apex/GoogleCalendarController.getCalendars';
import getEvents from '@salesforce/apex/GoogleCalendarController.getEvents';
import createEvent from '@salesforce/apex/GoogleCalendarController.createEvent';
import deleteEvent from '@salesforce/apex/GoogleCalendarController.deleteEvent';

export default class GoogleCalendarWorkflowPanel extends LightningElement {

    @track isConnected = false;
    @track connectedEmail = '';
    @track isLoading = false;
    @track activeTab = 'overview'; // 'overview', 'manage', 'create'
    
    // Calendars and Events Lists
    @track calendars = [];
    @track selectedCalendarId = 'primary';
    @track events = [];
    
    // Create Event Form state
    @track title = '';
    @track location = '';
    @track startDateTime = '';
    @track endDateTime = '';
    @track description = '';

    get isOverviewTab() { return this.activeTab === 'overview'; }
    get isManageTab() { return this.activeTab === 'manage'; }
    get isCreateTab() { return this.activeTab === 'create'; }

    get tabOverviewClass() { return `gc-nav-item ${this.activeTab === 'overview' ? 'active' : ''}`; }
    get tabManageClass() { return `gc-nav-item ${this.activeTab === 'manage' ? 'active' : ''}`; }
    get tabCreateClass() { return `gc-nav-item ${this.activeTab === 'create' ? 'active' : ''}`; }

    get hasEvents() { return this.events && this.events.length > 0; }

    connectedCallback() {
        this.loadStatus();
        window.addEventListener(
            'message',
            this.handleOAuthMessage.bind(this)
        );
    }

    async loadStatus() {
        this.isLoading = true;
        try {
            const result = await getConnectionStatus();
            if (result && result.Status__c === 'Connected') {
                this.isConnected = true;
                this.connectedEmail = result.Google_Email__c || 'bhavya.s.aa73b9b64add@agentforce.com';
                await this.fetchCalendarsList();
            } else {
                this.isConnected = false;
                this.connectedEmail = '';
            }
        } catch (error) {
            console.error('Error loading connection status:', error);
        } finally {
            this.isLoading = false;
        }
    }

    async handleConnect() {
        try {
            const authUrl = await getGoogleAuthUrl();
            window.open(
                authUrl,
                'GoogleOAuth',
                'width=700,height=800,resizable=yes,scrollbars=yes'
            );
        } catch (error) {
            console.error('Auth error:', error);
            this.showToast('Error', 'Failed to generate auth url', 'error');
        }
    }

    async handleOAuthMessage(event) {
        if (!event.data || !event.data.tokenResponse) {
            return;
        }
        
        this.isLoading = true;
        try {
            const tokenData = JSON.parse(event.data.tokenResponse);
            await saveConnection({
                accessToken: tokenData.access_token,
                refreshToken: tokenData.refresh_token || ''
            });
            this.showToast('Success', 'Successfully connected with Google Calendar', 'success');
            await this.loadStatus();
        } catch (error) {
            console.error('OAuth processing error:', error);
            this.showToast('Error', 'Failed to complete authentication', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleDisconnect() {
        if (!confirm('Are you sure you want to disconnect Google Calendar?')) {
            return;
        }
        this.isLoading = true;
        try {
            await disconnectCalendar();
            this.isConnected = false;
            this.connectedEmail = '';
            this.calendars = [];
            this.events = [];
            this.showToast('Disconnected', 'Google Calendar connection removed', 'info');
            this.activeTab = 'overview';
        } catch (error) {
            console.error('Error disconnecting:', error);
            this.showToast('Error', 'Failed to disconnect account', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async fetchCalendarsList() {
        try {
            const jsonStr = await getCalendars();
            const res = JSON.parse(jsonStr);
            if (res && res.items) {
                this.calendars = res.items.map(item => ({
                    label: item.summary,
                    value: item.id
                }));
                if (this.calendars.length > 0) {
                    this.selectedCalendarId = this.calendars[0].value;
                }
            }
        } catch (error) {
            console.error('Error fetching calendars:', error);
        }
    }

    async fetchEventsList() {
        if (!this.selectedCalendarId) return;
        this.isLoading = true;
        try {
            const jsonStr = await getEvents({ calendarId: this.selectedCalendarId });
            const res = JSON.parse(jsonStr);
            if (res && res.items) {
                this.events = res.items.map(item => {
                    const start = item.start.dateTime || item.start.date;
                    const end = item.end.dateTime || item.end.date;
                    return {
                        id: item.id,
                        title: item.summary || '(No Title)',
                        description: item.description || 'No description provided.',
                        location: item.location || 'N/A',
                        startFormatted: this.formatDateString(start),
                        endFormatted: this.formatDateString(end),
                        startRaw: start,
                        endRaw: end
                    };
                });
            } else {
                this.events = [];
            }
        } catch (error) {
            console.error('Error fetching events:', error);
            this.showToast('Error', 'Failed to fetch events from Google Calendar', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    handleTabChange(event) {
        this.activeTab = event.currentTarget.dataset.tab;
        if (this.activeTab === 'manage') {
            this.fetchEventsList();
        }
    }

    handleCalendarChange(event) {
        this.selectedCalendarId = event.detail.value;
        this.fetchEventsList();
    }

    handleInputChange(event) {
        const field = event.target.dataset.field;
        this[field] = event.target.value;
    }

    async handleCreateEvent(event) {
        event.preventDefault();
        
        if (!this.title || !this.startDateTime || !this.endDateTime) {
            this.showToast('Required', 'Please fill out Title, Start and End times', 'warning');
            return;
        }

        // Validate dates
        const start = new Date(this.startDateTime);
        const end = new Date(this.endDateTime);
        if (end <= start) {
            this.showToast('Invalid Dates', 'End Date & Time must be after Start Date & Time', 'warning');
            return;
        }

        this.isLoading = true;
        try {
            // Convert local datetime-local format to ISO 8601 strings
            const isoStart = new Date(this.startDateTime).toISOString();
            const isoEnd = new Date(this.endDateTime).toISOString();

            await createEvent({
                calendarId: this.selectedCalendarId,
                title: this.title,
                startDateTime: isoStart,
                endDateTime: isoEnd,
                description: this.description || '',
                location: this.location || ''
            });

            this.showToast('Event Created', 'Google Calendar event scheduled successfully', 'success');
            
            // Clear form
            this.title = '';
            this.location = '';
            this.startDateTime = '';
            this.endDateTime = '';
            this.description = '';

            // Switch to manage tab and refresh list
            this.activeTab = 'manage';
            await this.fetchEventsList();
        } catch (error) {
            console.error('Error creating event:', error);
            this.showToast('Error', 'Failed to schedule calendar event', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleDeleteEvent(event) {
        const eventId = event.currentTarget.dataset.id;
        if (!confirm('Are you sure you want to delete this event from Google Calendar?')) {
            return;
        }

        this.isLoading = true;
        try {
            await deleteEvent({
                calendarId: this.selectedCalendarId,
                eventId: eventId
            });
            this.showToast('Deleted', 'Calendar event removed successfully', 'success');
            await this.fetchEventsList();
        } catch (error) {
            console.error('Error deleting event:', error);
            this.showToast('Error', 'Failed to delete event from Google Calendar', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    formatDateString(isoString) {
        if (!isoString) return '';
        try {
            const date = new Date(isoString);
            return date.toLocaleString('en-US', {
                month: 'short',
                day: 'numeric',
                year: 'numeric',
                hour: '2-digit',
                minute: '2-digit',
                hour12: true
            });
        } catch (e) {
            return isoString;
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