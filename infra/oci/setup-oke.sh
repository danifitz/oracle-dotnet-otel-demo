#!/bin/bash
# OKE Cluster Setup Script for Oracle Cloud Infrastructure
# Region: uk-london-1
#
# Prerequisites:
# - OCI CLI installed and configured
# - Compartment OCID set in environment variable COMPARTMENT_ID
#
# Usage:
#   export COMPARTMENT_ID="ocid1.compartment.oc1..xxxxx"
#   ./setup-oke.sh

set -e

# Configuration
REGION="${OCI_REGION:-uk-london-1}"
CLUSTER_NAME="${CLUSTER_NAME:-oracle-demo-cluster}"
VCN_CIDR="10.0.0.0/16"
K8S_VERSION="v1.30.1"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Check prerequisites
if [ -z "$COMPARTMENT_ID" ]; then
    log_error "COMPARTMENT_ID environment variable is not set"
    echo "Usage: export COMPARTMENT_ID='ocid1.compartment.oc1..xxxxx' && ./setup-oke.sh"
    exit 1
fi

log_info "Setting up OKE cluster in region: $REGION"
log_info "Compartment: $COMPARTMENT_ID"
log_info "Cluster name: $CLUSTER_NAME"

# Step 1: Create VCN
log_info "Creating VCN..."
VCN_ID=$(oci network vcn create \
    --compartment-id "$COMPARTMENT_ID" \
    --display-name "oke-vcn-$CLUSTER_NAME" \
    --cidr-blocks "[\"$VCN_CIDR\"]" \
    --dns-label "okevcn" \
    --region "$REGION" \
    --query 'data.id' --raw-output)
log_info "VCN created: $VCN_ID"

# Step 2: Create Internet Gateway
log_info "Creating Internet Gateway..."
IGW_ID=$(oci network internet-gateway create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-igw" \
    --is-enabled true \
    --query 'data.id' --raw-output)
log_info "Internet Gateway created: $IGW_ID"

# Step 3: Create NAT Gateway
log_info "Creating NAT Gateway..."
NAT_ID=$(oci network nat-gateway create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-nat-gw" \
    --query 'data.id' --raw-output)
log_info "NAT Gateway created: $NAT_ID"

# Step 4: Create Service Gateway
log_info "Creating Service Gateway for Oracle Services (including ADB)..."
SERVICES_ID=$(oci network service list \
    --query 'data[?contains(name, `All`) && contains(name, `London`)].id | [0]' \
    --raw-output)

if [ -z "$SERVICES_ID" ] || [ "$SERVICES_ID" == "null" ]; then
    # Fallback to generic query
    SERVICES_ID=$(oci network service list \
        --query 'data[?contains(name, `All`)].id | [0]' \
        --raw-output)
fi

SGW_ID=$(oci network service-gateway create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-service-gw" \
    --services "[{\"serviceId\": \"$SERVICES_ID\"}]" \
    --query 'data.id' --raw-output)
log_info "Service Gateway created: $SGW_ID"

# Step 5: Create Route Tables
log_info "Creating route tables..."

# Public route table
PUBLIC_RT_ID=$(oci network route-table create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-public-rt" \
    --route-rules "[{\"destination\": \"0.0.0.0/0\", \"networkEntityId\": \"$IGW_ID\"}]" \
    --query 'data.id' --raw-output)
log_info "Public route table created: $PUBLIC_RT_ID"

# Get service CIDR for route rules
SERVICE_CIDR=$(oci network service list \
    --query 'data[?contains(name, `All`) && contains(name, `London`)].cidrBlock | [0]' \
    --raw-output 2>/dev/null || echo "all-lhr-services-in-oracle-services-network")

# Private route table (with NAT and Service Gateway)
PRIVATE_RT_ID=$(oci network route-table create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-private-rt" \
    --route-rules "[
        {\"destination\": \"0.0.0.0/0\", \"networkEntityId\": \"$NAT_ID\"},
        {\"destination\": \"$SERVICE_CIDR\", \"destinationType\": \"SERVICE_CIDR_BLOCK\", \"networkEntityId\": \"$SGW_ID\"}
    ]" \
    --query 'data.id' --raw-output)
log_info "Private route table created: $PRIVATE_RT_ID"

# Step 6: Create Security Lists
log_info "Creating security lists..."

# Worker node security list
WORKER_SL_ID=$(oci network security-list create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-worker-seclist" \
    --ingress-security-rules '[
        {"source": "10.0.10.0/24", "protocol": "all", "description": "Allow all traffic between workers"},
        {"source": "10.0.0.0/28", "protocol": "6", "tcpOptions": {"destinationPortRange": {"min": 10250, "max": 10250}}, "description": "K8s API to kubelet"},
        {"source": "10.0.0.0/28", "protocol": "6", "tcpOptions": {"destinationPortRange": {"min": 12250, "max": 12250}}, "description": "K8s control plane to worker"},
        {"source": "0.0.0.0/0", "protocol": "6", "tcpOptions": {"destinationPortRange": {"min": 22, "max": 22}}, "description": "SSH access"},
        {"source": "10.0.1.0/24", "protocol": "6", "tcpOptions": {"destinationPortRange": {"min": 30000, "max": 32767}}, "description": "NodePort from LB subnet"}
    ]' \
    --egress-security-rules '[
        {"destination": "0.0.0.0/0", "protocol": "all", "description": "Allow all outbound"}
    ]' \
    --query 'data.id' --raw-output)
log_info "Worker security list created: $WORKER_SL_ID"

# Step 7: Create Subnets
log_info "Creating subnets..."

# Get default security list for public subnets
DEFAULT_SL=$(oci network security-list list \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --query 'data[?contains("displayName", `Default`)].id | [0]' \
    --raw-output)

# K8s API Endpoint Subnet (public)
ENDPOINT_SUBNET_ID=$(oci network subnet create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-k8s-endpoint-subnet" \
    --cidr-block "10.0.0.0/28" \
    --route-table-id "$PUBLIC_RT_ID" \
    --security-list-ids "[\"$DEFAULT_SL\"]" \
    --dns-label "k8sapi" \
    --query 'data.id' --raw-output)
log_info "K8s endpoint subnet created: $ENDPOINT_SUBNET_ID"

# Load Balancer Subnet (public)
LB_SUBNET_ID=$(oci network subnet create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-lb-subnet" \
    --cidr-block "10.0.1.0/24" \
    --route-table-id "$PUBLIC_RT_ID" \
    --security-list-ids "[\"$DEFAULT_SL\"]" \
    --dns-label "lb" \
    --query 'data.id' --raw-output)
log_info "Load Balancer subnet created: $LB_SUBNET_ID"

# Worker Node Subnet (private)
WORKER_SUBNET_ID=$(oci network subnet create \
    --compartment-id "$COMPARTMENT_ID" \
    --vcn-id "$VCN_ID" \
    --display-name "oke-worker-subnet" \
    --cidr-block "10.0.10.0/24" \
    --route-table-id "$PRIVATE_RT_ID" \
    --security-list-ids "[\"$WORKER_SL_ID\"]" \
    --prohibit-public-ip-on-vnic true \
    --dns-label "workers" \
    --query 'data.id' --raw-output)
log_info "Worker subnet created: $WORKER_SUBNET_ID"

# Step 8: Create OKE Cluster
log_info "Creating OKE cluster (this may take 10-15 minutes)..."
CLUSTER_ID=$(oci ce cluster create \
    --compartment-id "$COMPARTMENT_ID" \
    --name "$CLUSTER_NAME" \
    --vcn-id "$VCN_ID" \
    --kubernetes-version "$K8S_VERSION" \
    --endpoint-subnet-id "$ENDPOINT_SUBNET_ID" \
    --service-lb-subnet-ids "[\"$LB_SUBNET_ID\"]" \
    --endpoint-public-ip-enabled true \
    --query 'data.id' --raw-output)
log_info "Cluster creation initiated: $CLUSTER_ID"

# Wait for cluster to be active
log_info "Waiting for cluster to become active..."
while true; do
    STATUS=$(oci ce cluster get --cluster-id "$CLUSTER_ID" --query 'data."lifecycle-state"' --raw-output)
    if [ "$STATUS" == "ACTIVE" ]; then
        log_info "Cluster is now ACTIVE!"
        break
    elif [ "$STATUS" == "FAILED" ]; then
        log_error "Cluster creation failed!"
        exit 1
    fi
    echo -n "."
    sleep 30
done

# Step 9: Create Node Pool
log_info "Creating node pool..."

# Get the latest Oracle Linux image for OKE
IMAGE_ID=$(oci compute image list \
    --compartment-id "$COMPARTMENT_ID" \
    --operating-system "Oracle Linux" \
    --operating-system-version "8" \
    --shape "VM.Standard.E4.Flex" \
    --sort-by "TIMECREATED" \
    --sort-order "DESC" \
    --query 'data[?contains("displayName", `OKE`)].id | [0]' \
    --raw-output)

# Get availability domain
AD=$(oci iam availability-domain list \
    --compartment-id "$COMPARTMENT_ID" \
    --query 'data[0].name' --raw-output)

NODE_POOL_ID=$(oci ce node-pool create \
    --compartment-id "$COMPARTMENT_ID" \
    --cluster-id "$CLUSTER_ID" \
    --name "pool1" \
    --kubernetes-version "$K8S_VERSION" \
    --node-shape "VM.Standard.E4.Flex" \
    --node-shape-config '{"ocpus": 2, "memoryInGBs": 16}' \
    --node-source-details "{\"sourceType\": \"IMAGE\", \"imageId\": \"$IMAGE_ID\"}" \
    --size 2 \
    --placement-configs "[{\"availabilityDomain\": \"$AD\", \"subnetId\": \"$WORKER_SUBNET_ID\"}]" \
    --query 'data.id' --raw-output)
log_info "Node pool creation initiated: $NODE_POOL_ID"

# Step 10: Configure kubectl
log_info "Configuring kubectl..."
mkdir -p ~/.kube
oci ce cluster create-kubeconfig \
    --cluster-id "$CLUSTER_ID" \
    --file ~/.kube/config \
    --region "$REGION" \
    --token-version 2.0.0 \
    --kube-endpoint PUBLIC_ENDPOINT

log_info "Waiting for nodes to be ready..."
sleep 60  # Give nodes time to start

# Wait for nodes
for i in {1..20}; do
    READY_NODES=$(kubectl get nodes --no-headers 2>/dev/null | grep -c "Ready" || echo "0")
    if [ "$READY_NODES" -ge 1 ]; then
        log_info "Nodes are ready!"
        kubectl get nodes
        break
    fi
    echo -n "."
    sleep 30
done

echo ""
echo "=========================================="
echo -e "${GREEN}OKE Cluster Setup Complete!${NC}"
echo "=========================================="
echo ""
echo "Cluster ID: $CLUSTER_ID"
echo "VCN ID: $VCN_ID"
echo ""
echo "Next steps:"
echo "1. Update k8s/secret.yaml with your Oracle ADB credentials"
echo "2. Build and push your Docker image:"
echo "   docker build -t $REGION.ocir.io/<namespace>/oracle-demo:latest ./OracleDemo"
echo "   docker push $REGION.ocir.io/<namespace>/oracle-demo:latest"
echo ""
echo "3. Create OCIR secret for image pull:"
echo "   kubectl create secret docker-registry ocir-secret \\"
echo "     --docker-server=$REGION.ocir.io \\"
echo "     --docker-username='<tenancy-namespace>/<username>' \\"
echo "     --docker-password='<auth-token>' \\"
echo "     -n oracle-demo"
echo ""
echo "4. Deploy the application:"
echo "   kubectl apply -k k8s/"
echo ""
echo "5. Get the Load Balancer IP:"
echo "   kubectl get svc -n oracle-demo"

