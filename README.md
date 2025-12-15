# Oracle Demo - Exception Generator

A .NET 9 demonstration application that connects to Oracle Cloud Database and demonstrates Oracle exception handling, specifically the ORA-12899 (value too large for column) error.

## Features

- **Successful Query**: Executes `SELECT SYSDATE, USER FROM DUAL` to verify database connectivity
- **Exception Generator**: Triggers ORA-12899 by inserting a value too large for a VARCHAR2(1) column
- **Modern Web UI**: Dark-themed interface with real-time feedback
- **Kubernetes Ready**: Full k8s deployment manifests included
- **OpenTelemetry Instrumentation**: Auto-instrumentation with Oracle database tracing support

## Project Structure

```
├── OracleDemo/
│   ├── Controllers/
│   │   └── DatabaseController.cs    # API endpoints
│   ├── Services/
│   │   └── OracleService.cs         # Oracle database operations
│   ├── wwwroot/
│   │   └── index.html               # Web frontend
│   ├── Program.cs                   # Application entry point
│   ├── appsettings.json             # Configuration
│   ├── Dockerfile                   # Container build
│   └── OracleDemo.csproj            # Project file
├── k8s/
│   ├── namespace.yaml               # Kubernetes namespace
│   ├── configmap.yaml               # Application configuration
│   ├── secret.yaml                  # Database credentials
│   ├── deployment.yaml              # Pod deployment (with OTel annotation)
│   ├── service.yaml                 # ClusterIP service
│   ├── ingress.yaml                 # Ingress configuration
│   ├── kustomization.yaml           # Kustomize configuration
│   └── otel-operator/               # OpenTelemetry Operator setup
│       ├── 00-namespaces.yaml       # cert-manager & otel namespaces
│       ├── 01-cert-manager.yaml     # cert-manager install instructions
│       ├── 02-otel-operator.yaml    # OTel Operator install instructions
│       ├── 03-instrumentation.yaml  # .NET auto-instrumentation config
│       ├── 04-otel-collector.yaml   # OpenTelemetry Collector
│       ├── install.sh               # One-click installation script
│       └── README.md                # Detailed setup instructions
└── README.md
```

## Prerequisites

- .NET 9 SDK
- Docker (for containerization)
- Kubernetes cluster (for deployment)
- Oracle Cloud Autonomous Database

## Local Development

### 1. Configure Database Connection

Edit `OracleDemo/appsettings.json` with your Oracle Cloud DB credentials:

```json
{
  "ConnectionStrings": {
    "OracleDb": "User Id=ADMIN;Password=YOUR_PASSWORD;Data Source=(description=(retry_count=20)(retry_delay=3)(address=(protocol=tcps)(port=1522)(host=adb.YOUR_REGION.oraclecloud.com))(connect_data=(service_name=YOUR_DB_NAME_high.adb.oraclecloud.com))(security=(ssl_server_dn_match=yes)))"
  }
}
```

### 2. Run Locally

```bash
cd OracleDemo
dotnet restore
dotnet run
```

Navigate to `http://localhost:5000` to access the web UI.

## Docker Build

```bash
cd OracleDemo
docker build -t oracle-demo:latest .
docker run -p 8080:8080 \
  -e "ConnectionStrings__OracleDb=YOUR_CONNECTION_STRING" \
  oracle-demo:latest
```

## Kubernetes Deployment

### 1. Update Secrets

Edit `k8s/secret.yaml` with your Oracle Cloud credentials:

```yaml
stringData:
  ORACLE_USER: "ADMIN"
  ORACLE_PASSWORD: "your-actual-password"
  ORACLE_CONNECTION_STRING: "(description=...your-connection-string...)"
```

### 2. Deploy Using Kustomize

```bash
# Build and push Docker image to your registry
docker build -t your-registry/oracle-demo:latest ./OracleDemo
docker push your-registry/oracle-demo:latest

# Update image in deployment.yaml to point to your registry

# Deploy to Kubernetes
kubectl apply -k k8s/

# Verify deployment
kubectl get pods -n oracle-demo
kubectl get svc -n oracle-demo
```

### 3. Access the Application

**Port Forward (for testing):**
```bash
kubectl port-forward svc/oracle-demo 8080:80 -n oracle-demo
```

Then navigate to `http://localhost:8080`

**Via Ingress:**
Add `oracle-demo.local` to your `/etc/hosts` or configure DNS, then access `http://oracle-demo.local`

## OpenTelemetry Setup

This project includes complete OpenTelemetry Operator deployment with .NET auto-instrumentation for tracing Oracle database calls.

### Quick Install

```bash
cd k8s/otel-operator
chmod +x install.sh
./install.sh
```

### Manual Install

1. **Install cert-manager** (required for OTel Operator webhooks):
```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.16.2/cert-manager.yaml
kubectl wait --for=condition=Available deployment/cert-manager -n cert-manager --timeout=300s
```

2. **Install OpenTelemetry Operator**:
```bash
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm install opentelemetry-operator open-telemetry/opentelemetry-operator \
  --namespace opentelemetry-operator-system --create-namespace \
  --set admissionWebhooks.certManager.enabled=true
```

3. **Deploy Instrumentation and Collector**:
```bash
kubectl apply -k k8s/otel-operator/
```

### .NET Auto-Instrumentation Image

The Instrumentation resource uses the latest .NET auto-instrumentation agent:
```yaml
image: ghcr.io/open-telemetry/opentelemetry-dotnet-instrumentation:v1.9.0
```

### Oracle Instrumentation Environment Variables

```yaml
env:
  # Enable Oracle.ManagedDataAccess tracing
  - name: OTEL_DOTNET_AUTO_TRACES_ADDITIONAL_SOURCES
    value: "Oracle.ManagedDataAccess"
  
  # Capture SQL query text in spans
  - name: OTEL_DOTNET_AUTO_SQLCLIENT_SET_DBSTATEMENT_FOR_TEXT
    value: "true"
```

### Viewing Traces

```bash
# View collector logs (traces logged in debug mode)
kubectl logs -f deployment/otel-collector-collector -n opentelemetry-operator-system
```

See `k8s/otel-operator/README.md` for detailed configuration options.

## API Endpoints

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/database/health` | Health check |
| GET | `/api/database/success` | Execute successful query |
| POST | `/api/database/trigger-error` | Trigger ORA-12899 exception |

## Expected Exception Output

When clicking "Trigger ORA-12899", you'll see an exception like:

```
Oracle.ManagedDataAccess.Client.OracleException (0x80004005): 
ORA-12899: value too large for column "ELECTRICITY"."CONTRACT"."UOM" 
(actual: 3, maximum: 1)
```

This occurs because the demo inserts "KWH" (3 characters) into a VARCHAR2(1) column.

## Oracle Cloud Database Setup

The application automatically creates the required schema and table:

```sql
-- Created automatically by the application
CREATE TABLE ELECTRICITY.CONTRACT (
    ID VARCHAR2(20) PRIMARY KEY,
    UOM VARCHAR2(1) NOT NULL  -- Intentionally small to trigger errors
);
```

## Troubleshooting

### Connection Issues
- Ensure your Oracle Cloud DB allows connections from your IP/cluster
- Verify the connection string format matches Oracle Cloud's format
- Check that wallet files are accessible if using mTLS

### Permission Issues
- The ADMIN user may not be able to create other schemas
- You may need to modify the table to use your existing schema

## License

MIT

