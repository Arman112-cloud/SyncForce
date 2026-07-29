public with sharing class ShopifyIntegrationService {
    
    public class ShopifyCredentials {
        public String authHeader;
        public String shopUrl;
    }

    public static ShopifyCredentials getCredentials(Id connectionId) {
        Connection__c conn;
        if (connectionId != null) {
            conn = [SELECT Token__c, Instance_URL__c FROM Connection__c WHERE Id = :connectionId LIMIT 1];
        } else {
            conn = [SELECT Token__c, Instance_URL__c FROM Connection__c WHERE Type__c = 'Shopify' AND Status__c = 'Active' ORDER BY CreatedDate DESC LIMIT 1];
        }
        
        ShopifyCredentials creds = new ShopifyCredentials();
        if (conn.Token__c != null && conn.Token__c.startsWith('mock_')) {
            creds.authHeader = 'Mock';
            creds.shopUrl = 'https://mock.myshopify.com';
        } else {
            creds.authHeader = conn.Token__c;
            creds.shopUrl = 'https://' + conn.Instance_URL__c;
        }
        return creds;
    }

    public static void createCustomer(Workflow_Step__c step, Id recordId, Id connectionId) {
        // Build Shopify Customer Payload from Contact
        Contact c = [SELECT FirstName, LastName, Email, Phone FROM Contact WHERE Id = :recordId LIMIT 1];
        
        Map<String, Object> customer = new Map<String, Object>{
            'first_name' => c.FirstName,
            'last_name' => c.LastName,
            'email' => c.Email,
            'phone' => c.Phone
        };
        
        Map<String, Object> payload = new Map<String, Object>{
            'customer' => customer
        };
        
        ShopifyCredentials creds = getCredentials(connectionId);
        if (creds.authHeader == 'Mock') {
            System.debug('Mock: Shopify Customer Created ' + c.Email);
            return;
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint(creds.shopUrl + '/admin/api/2024-01/customers.json');
        req.setMethod('POST');
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(payload));
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 201 && res.getStatusCode() != 200) {
            throw new CalloutException('Shopify Create Customer Error: ' + res.getBody());
        }
        System.debug('Shopify Customer Created: ' + res.getBody());
    }

    public static void createProduct(Workflow_Step__c step, Id recordId, Id connectionId) {
        Product2 p = [SELECT Name, Description, ProductCode FROM Product2 WHERE Id = :recordId LIMIT 1];
        
        Map<String, Object> product = new Map<String, Object>{
            'title' => p.Name,
            'body_html' => p.Description,
            'vendor' => 'Salesforce SyncForce',
            'product_type' => 'Standard'
        };
        
        Map<String, Object> payload = new Map<String, Object>{
            'product' => product
        };
        
        ShopifyCredentials creds = getCredentials(connectionId);
        if (creds.authHeader == 'Mock') {
            System.debug('Mock: Shopify Product Created ' + p.Name);
            return;
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint(creds.shopUrl + '/admin/api/2024-01/products.json');
        req.setMethod('POST');
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(payload));
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 201 && res.getStatusCode() != 200) {
            throw new CalloutException('Shopify Create Product Error: ' + res.getBody());
        }
        System.debug('Shopify Product Created: ' + res.getBody());
    }
    
    public static void createOrder(Workflow_Step__c step, Id recordId, Id connectionId) {
        Order o = [SELECT OrderNumber, TotalAmount FROM Order WHERE Id = :recordId LIMIT 1];
        
        // A minimal Shopify Order
        Map<String, Object> order = new Map<String, Object>{
            'line_items' => new List<Object>{
                new Map<String, Object>{
                    'title' => 'Salesforce Order ' + o.OrderNumber,
                    'price' => o.TotalAmount != null ? String.valueOf(o.TotalAmount) : '0.00',
                    'quantity' => 1
                }
            }
        };
        
        Map<String, Object> payload = new Map<String, Object>{
            'order' => order
        };
        
        ShopifyCredentials creds = getCredentials(connectionId);
        if (creds.authHeader == 'Mock') {
            System.debug('Mock: Shopify Order Created ' + o.OrderNumber);
            return;
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint(creds.shopUrl + '/admin/api/2024-01/orders.json');
        req.setMethod('POST');
        req.setHeader('X-Shopify-Access-Token', creds.authHeader);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(payload));
        
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 201 && res.getStatusCode() != 200) {
            throw new CalloutException('Shopify Create Order Error: ' + res.getBody());
        }
        System.debug('Shopify Order Created: ' + res.getBody());
    }
}
