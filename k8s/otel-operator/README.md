# OpenTelemetry Operator Setup

This folder contains Kubernetes manifests for deploying the OpenTelemetry Operator with .NET auto-instrumentation support for Oracle database tracing and Azure Service Bus.

**Note:** This setup does NOT include an OpenTelemetry Collector. You need to provide your own OTLP-compatible collector (e.g., Grafana Alloy, Grafana Agent, or custom OTel Collector).

## Components

| File | Description |
|------|-------------|
| `00-namespaces.yaml` | Namespaces for cert-manager and otel-operator |
| `01-cert-manager.yaml` | Installation instructions for cert-manager |
| `02-otel-operator.yaml` | Installation instructions for OpenTelemetry Operator |
| `03-instrumentation.yaml` | .NET Instrumentation resource with Oracle + Azure Service Bus support |

## Installation

### Step 1: Install cert-manager

cert-manager is required for the OpenTelemetry Operator's webhook certificates.

```bash
# Install cert-manager v1.16.2
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.16.2/cert-manager.yaml

# Wait for cert-manager to be ready
kubectl wait --for=condition=Available deployment/cert-manager -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-webhook -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-cainjector -n cert-manager --timeout=300s
```

### Step 2: Install OpenTelemetry Operator

```bash
# Add Helm repo
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm repo update

# Install the operator
helm install opentelemetry-operator open-telemetry/opentelemetry-operator \
  --namespace opentelemetry-operator-system \
  --create-namespace \
  --set admissionWebhooks.certManager.enabled=true \
  --set manager.image.tag=0.114.0

# Wait for operator to be ready
kubectl wait --for=condition=Available deployment/opentelemetry-operator-controller-manager \
  -n opentelemetry-operator-system --timeout=300s
```

### Step 3: Install Your OTLP Collector

Install your preferred OTLP collector. Examples:
- Grafana k8s monitoring helm chart
- Grafana Alloy
- Custom OpenTelemetry Collector

### Step 4: Update Instrumentation Endpoint

Edit `03-instrumentation.yaml` and update the exporter endpoint to point to your collector:

```yaml
spec:
  exporter:
    endpoint: http://YOUR-COLLECTOR-SERVICE:4317
```

### Step 5: Deploy Instrumentation

```bash
# Apply the namespaces first
kubectl apply -f 00-namespaces.yaml

# Apply the instrumentation resource
kubectl apply -f 03-instrumentation.yaml

# Or use kustomize
kubectl apply -k .
```

### Step 6: Deploy Your Application

The application deployment in `../deployment.yaml` already has the auto-instrumentation annotation:

```yaml
annotations:
  instrumentation.opentelemetry.io/inject-dotnet: "true"
```

Deploy the application:

```bash
kubectl apply -k ../
```

## .NET Instrumentation Image

The Instrumentation resource uses the latest .NET auto-instrumentation image:

```yaml
image: ghcr.io/open-telemetry/opentelemetry-dotnet-instrumentation:v1.13.0
```

Check for newer versions at: https://github.com/open-telemetry/opentelemetry-dotnet-instrumentation/releases

## Enabled Instrumentation

### Oracle Instrumentation

```yaml
env:
  - name: OTEL_DOTNET_AUTO_TRACES_ADDITIONAL_SOURCES
    value: "Oracle.ManagedDataAccess"
  - name: OTEL_DOTNET_AUTO_SQLCLIENT_SET_DBSTATEMENT_FOR_TEXT
    value: "true"
```

### Azure Service Bus (Experimental)

```yaml
env:
  - name: OTEL_DOTNET_AUTO_TRACES_AZURE_EXPERIMENTAL_ENABLE_MESSAGING_INSTRUMENTATION
    value: "true"
```

## Troubleshooting

### Check if instrumentation is injected

```bash
# Describe the pod to see injected containers/volumes
kubectl describe pod -l app.kubernetes.io/name=oracle-demo -n oracle-demo
```

### Check operator logs

```bash
kubectl logs -f deployment/opentelemetry-operator-controller-manager \
  -n opentelemetry-operator-system
```

### Verify Instrumentation resource

```bash
kubectl get instrumentation -n oracle-demo
kubectl describe instrumentation dotnet-instrumentation -n oracle-demo
```

### Verify telemetry is being sent

Check your collector's logs to confirm traces are being received from the instrumented application.
