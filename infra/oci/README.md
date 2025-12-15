# Oracle Cloud Infrastructure (OCI) Setup

This guide covers setting up an OKE (Oracle Kubernetes Engine) cluster in the uk-london-1 region with networking configured for:
- External access to the application via Load Balancer
- Private connectivity to Oracle Autonomous Database

## Prerequisites

1. **OCI Account** with appropriate permissions
2. **OCI CLI** installed and configured
3. **kubectl** installed
4. **Oracle Autonomous Database** already provisioned

## Quick Setup (OCI CLI)

### 1. Set Environment Variables

```bash
export OCI_REGION="uk-london-1"
export COMPARTMENT_ID="ocid1.compartment.oc1..your-compartment-id"
export CLUSTER_NAME="oracle-demo-cluster"
```

### 2. Create VCN and Subnets

Run the setup script:

```bash
chmod +x setup-oke.sh
./setup-oke.sh
```

Or follow the manual steps below.

## Manual Setup Steps

### Step 1: Create VCN (Virtual Cloud Network)

```bash
# Create VCN
oci network vcn create \
  --compartment-id $COMPARTMENT_ID \
  --display-name "oke-vcn" \
  --cidr-blocks '["10.0.0.0/16"]' \
  --dns-label "okevcn" \
  --region $OCI_REGION
```

### Step 2: Create Internet Gateway

```bash
# Get VCN OCID
VCN_ID=$(oci network vcn list --compartment-id $COMPARTMENT_ID --display-name "oke-vcn" --query 'data[0].id' --raw-output)

# Create Internet Gateway
oci network internet-gateway create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-internet-gateway" \
  --is-enabled true
```

### Step 3: Create NAT Gateway (for private subnets)

```bash
oci network nat-gateway create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-nat-gateway"
```

### Step 4: Create Service Gateway (for Oracle Services including ADB)

```bash
# Get the service OCID for Oracle Services
SERVICES_OCID=$(oci network service list --query 'data[?contains("name", `All`)].id | [0]' --raw-output)

oci network service-gateway create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-service-gateway" \
  --services "[{\"serviceId\": \"$SERVICES_OCID\"}]"
```

### Step 5: Create Route Tables

```bash
# Get gateway OCIDs
IGW_ID=$(oci network internet-gateway list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --query 'data[0].id' --raw-output)
NAT_ID=$(oci network nat-gateway list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --query 'data[0].id' --raw-output)
SGW_ID=$(oci network service-gateway list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --query 'data[0].id' --raw-output)

# Public Route Table (for Load Balancers)
oci network route-table create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-public-rt" \
  --route-rules "[{\"destination\": \"0.0.0.0/0\", \"networkEntityId\": \"$IGW_ID\"}]"

# Private Route Table (for worker nodes - can reach ADB via Service Gateway)
oci network route-table create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-private-rt" \
  --route-rules "[{\"destination\": \"0.0.0.0/0\", \"networkEntityId\": \"$NAT_ID\"}, {\"destination\": \"all-lhr-services-in-oracle-services-network\", \"destinationType\": \"SERVICE_CIDR_BLOCK\", \"networkEntityId\": \"$SGW_ID\"}]"
```

### Step 6: Create Security Lists

```bash
# Get default security list and update, or create new ones
# (See security-list.json for full rules)

# Worker Node Security List
oci network security-list create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-worker-seclist" \
  --ingress-security-rules file://security-rules-ingress.json \
  --egress-security-rules file://security-rules-egress.json
```

### Step 7: Create Subnets

```bash
# Get route table and security list OCIDs
PUBLIC_RT=$(oci network route-table list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --display-name "oke-public-rt" --query 'data[0].id' --raw-output)
PRIVATE_RT=$(oci network route-table list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --display-name "oke-private-rt" --query 'data[0].id' --raw-output)

# Kubernetes API Endpoint Subnet (public for easy access)
oci network subnet create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-k8s-endpoint-subnet" \
  --cidr-block "10.0.0.0/28" \
  --route-table-id $PUBLIC_RT \
  --dns-label "k8sapi"

# Load Balancer Subnet (public)
oci network subnet create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-lb-subnet" \
  --cidr-block "10.0.1.0/24" \
  --route-table-id $PUBLIC_RT \
  --dns-label "lb"

# Worker Node Subnet (private - can reach ADB)
oci network subnet create \
  --compartment-id $COMPARTMENT_ID \
  --vcn-id $VCN_ID \
  --display-name "oke-worker-subnet" \
  --cidr-block "10.0.10.0/24" \
  --route-table-id $PRIVATE_RT \
  --prohibit-public-ip-on-vnic true \
  --dns-label "workers"
```

### Step 8: Create OKE Cluster

```bash
# Get subnet OCIDs
ENDPOINT_SUBNET=$(oci network subnet list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --display-name "oke-k8s-endpoint-subnet" --query 'data[0].id' --raw-output)
LB_SUBNET=$(oci network subnet list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --display-name "oke-lb-subnet" --query 'data[0].id' --raw-output)
WORKER_SUBNET=$(oci network subnet list --compartment-id $COMPARTMENT_ID --vcn-id $VCN_ID --display-name "oke-worker-subnet" --query 'data[0].id' --raw-output)

# Create the cluster
oci ce cluster create \
  --compartment-id $COMPARTMENT_ID \
  --name $CLUSTER_NAME \
  --vcn-id $VCN_ID \
  --kubernetes-version "v1.30.1" \
  --endpoint-subnet-id $ENDPOINT_SUBNET \
  --service-lb-subnet-ids "[\"$LB_SUBNET\"]" \
  --endpoint-public-ip-enabled true \
  --region $OCI_REGION
```

### Step 9: Create Node Pool

```bash
# Wait for cluster to be ACTIVE
CLUSTER_ID=$(oci ce cluster list --compartment-id $COMPARTMENT_ID --name $CLUSTER_NAME --query 'data[0].id' --raw-output)

# Create node pool with 2 small nodes (good for demo)
oci ce node-pool create \
  --compartment-id $COMPARTMENT_ID \
  --cluster-id $CLUSTER_ID \
  --name "pool1" \
  --kubernetes-version "v1.30.1" \
  --node-shape "VM.Standard.E4.Flex" \
  --node-shape-config '{"ocpus": 2, "memoryInGBs": 16}' \
  --node-source-details '{"sourceType": "IMAGE", "imageId": "ocid1.image.oc1.uk-london-1.your-image-id"}' \
  --size 2 \
  --placement-configs "[{\"availabilityDomain\": \"UK-LONDON-1-AD-1\", \"subnetId\": \"$WORKER_SUBNET\"}]"
```

### Step 10: Configure kubectl

```bash
# Generate kubeconfig
oci ce cluster create-kubeconfig \
  --cluster-id $CLUSTER_ID \
  --file $HOME/.kube/config \
  --region $OCI_REGION \
  --token-version 2.0.0 \
  --kube-endpoint PUBLIC_ENDPOINT

# Verify connection
kubectl get nodes
```

## Connecting to Oracle Autonomous Database

### Option 1: Private Endpoint (Recommended)

If your ADB has a private endpoint in the same VCN or a peered VCN:

1. Ensure the ADB private endpoint is in a subnet that allows traffic from the worker subnet
2. Add a Network Security Group rule allowing port 1522 from the worker subnet CIDR (10.0.10.0/24)
3. Use the private endpoint connection string in your application

### Option 2: Service Gateway (for ADB with public endpoint)

The Service Gateway created above allows worker nodes to reach Oracle services (including ADB) without going through the internet.

### Update Application Secret

Update `k8s/secret.yaml` with your ADB connection string:

```yaml
stringData:
  ORACLE_USER: "ADMIN"
  ORACLE_PASSWORD: "your-adb-password"
  ORACLE_CONNECTION_STRING: "(description=(retry_count=20)(retry_delay=3)(address=(protocol=tcps)(port=1522)(host=adb.uk-london-1.oraclecloud.com))(connect_data=(service_name=xxx_dbname_high.adb.oraclecloud.com))(security=(ssl_server_dn_match=yes)))"
```

## Deploy the Application

```bash
# Build and push image to OCI Container Registry
docker build -t uk-london-1.ocir.io/<namespace>/oracle-demo:latest ./OracleDemo
docker push uk-london-1.ocir.io/<namespace>/oracle-demo:latest

# Update deployment.yaml with your image
# Then deploy
kubectl apply -k k8s/

# Get the Load Balancer IP
kubectl get svc -n oracle-demo
```

## Network Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                         VCN (10.0.0.0/16)                       │
│                                                                 │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐ │
│  │  K8s Endpoint   │  │  Load Balancer  │  │  Worker Nodes   │ │
│  │  10.0.0.0/28    │  │  10.0.1.0/24    │  │  10.0.10.0/24   │ │
│  │  (Public)       │  │  (Public)       │  │  (Private)      │ │
│  └────────┬────────┘  └────────┬────────┘  └────────┬────────┘ │
│           │                    │                    │          │
│           └──────────┬─────────┴────────────────────┘          │
│                      │                                          │
│              ┌───────┴───────┐                                  │
│              │ Internet GW   │                                  │
│              └───────┬───────┘                                  │
└──────────────────────┼──────────────────────────────────────────┘
                       │
                   Internet
                       │
                    Users

Worker Nodes → NAT Gateway → Internet (for pulling images)
Worker Nodes → Service Gateway → Oracle ADB (private path)
```

## Costs

Estimated monthly costs for a small demo cluster:
- OKE Control Plane: Free (enhanced cluster has a cost)
- 2x VM.Standard.E4.Flex (2 OCPU, 16GB): ~$50-70/month
- Load Balancer (flexible): ~$10-20/month
- VCN/Gateways: Minimal data transfer costs

**Total: ~$60-100/month for a small demo cluster**

## Cleanup

```bash
# Delete in reverse order
kubectl delete -k k8s/
oci ce node-pool delete --node-pool-id <node-pool-id> --force
oci ce cluster delete --cluster-id $CLUSTER_ID --force
# Then delete VCN resources...
```

