#!/bin/bash
# OpenTelemetry Operator Installation Script
# This script installs cert-manager and the OpenTelemetry Operator with
# .NET auto-instrumentation support for Oracle database tracing.
#
# Can be run from any directory - uses script's location for relative paths.

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$(dirname "$SCRIPT_DIR")")"

CERT_MANAGER_VERSION="v1.19.2"
OTEL_OPERATOR_VERSION="0.141.0"

echo "=========================================="
echo "OpenTelemetry Operator Installation"
echo "=========================================="
echo ""

# Check prerequisites
command -v kubectl >/dev/null 2>&1 || { echo "kubectl is required but not installed. Aborting." >&2; exit 1; }
command -v helm >/dev/null 2>&1 || { echo "helm is required but not installed. Aborting." >&2; exit 1; }

# Step 0: Install Grafana K8s Monitoring
echo "Step 0: Installing Grafana K8s Monitoring..."
helm repo add grafana https://grafana.github.io/helm-charts &&
  helm repo update &&
  helm upgrade --install --atomic --timeout 300s grafana-k8s-monitoring grafana/k8s-monitoring \
    --namespace "grafana" --create-namespace --values "${SCRIPT_DIR}/../grafana/values.yaml"
echo "✓ Grafana K8s Monitoring installed!"
echo ""

# Step 1: Install cert-manager
echo "Step 1: Installing cert-manager ${CERT_MANAGER_VERSION}..."
kubectl apply -f "https://github.com/cert-manager/cert-manager/releases/download/${CERT_MANAGER_VERSION}/cert-manager.yaml"

echo "Waiting for cert-manager to be ready..."
kubectl wait --for=condition=Available deployment/cert-manager -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-webhook -n cert-manager --timeout=300s
kubectl wait --for=condition=Available deployment/cert-manager-cainjector -n cert-manager --timeout=300s
echo "✓ cert-manager is ready!"
echo ""

# Step 2: Install OpenTelemetry Operator
echo "Step 2: Installing OpenTelemetry Operator ${OTEL_OPERATOR_VERSION}..."
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts 2>/dev/null || true
helm repo update

helm upgrade --install opentelemetry-operator open-telemetry/opentelemetry-operator \
  --namespace opentelemetry-operator-system \
  --create-namespace \
  --set admissionWebhooks.certManager.enabled=true \
  --set manager.image.tag="${OTEL_OPERATOR_VERSION}" \
  --wait

echo "Waiting for OpenTelemetry Operator to be ready..."
# Try both possible deployment names (varies by chart version)
kubectl wait --for=condition=Available deployment -l app.kubernetes.io/name=opentelemetry-operator \
  -n opentelemetry-operator-system --timeout=300s 2>/dev/null || \
kubectl wait --for=condition=Available deployment/opentelemetry-operator \
  -n opentelemetry-operator-system --timeout=300s 2>/dev/null || \
kubectl wait --for=condition=Available deployment/opentelemetry-operator-controller-manager \
  -n opentelemetry-operator-system --timeout=300s
echo "✓ OpenTelemetry Operator is ready!"
echo ""

# Step 3: Apply namespaces
echo "Step 3: Creating namespaces..."
kubectl apply -f "${SCRIPT_DIR}/00-namespaces.yaml"
echo "✓ Namespaces created!"
echo ""

# Step 4: Create Instrumentation resource
echo "Step 4: Creating .NET Instrumentation resource..."
kubectl apply -f "${SCRIPT_DIR}/03-instrumentation.yaml"
echo "✓ Instrumentation resource created!"
echo ""

echo "=========================================="
echo "Installation Complete!"
echo "=========================================="
echo ""
echo "Next steps:"
echo "1. Update k8s/secret.yaml with your Oracle credentials"
echo "2. Build and push your Docker image: ./scripts/build-and-push-gcp.sh"
echo "3. Deploy the application: kubectl apply -k k8s/"
echo ""
echo "To verify the installation:"
echo "  kubectl get pods -n opentelemetry-operator-system"
echo "  kubectl get instrumentation -n oracle-demo"

