# Google Cloud Platform - GKE Cluster Setup

This Terraform configuration creates a GKE cluster in GCP with networking configured for:
- External access to the application via Load Balancer
- Private nodes with NAT for outbound connectivity to Oracle ADB

## Prerequisites

1. **GCP Account** with a project
2. **gcloud CLI** installed and authenticated
3. **Terraform** or **OpenTofu** installed
4. **Oracle Autonomous Database** with ACL configured

## Quick Start

### 1. Authenticate with GCP

```bash
gcloud auth login
gcloud auth application-default login
```

### 2. Configure Variables

```bash
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your project ID
```

### 3. Deploy

```bash
terraform init
terraform plan
terraform apply
```

### 4. Configure kubectl

```bash
gcloud container clusters get-credentials oracle-demo-cluster --zone europe-west2-a --project YOUR_PROJECT_ID
```

### 5. Add NAT IP to Oracle DB ACL

After deployment, Terraform outputs the NAT IP. Add this to your Oracle ADB ACL:

1. OCI Console → Autonomous Database → Your DB
2. Network → Access control list → Edit
3. Add the NAT IP from Terraform output

## Network Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    VPC (10.0.0.0/24) - europe-west2             │
│                                                                 │
│  ┌─────────────────┐  ┌─────────────────────────────────────┐  │
│  │  GKE Control    │  │  GKE Node Pool (Private)            │  │
│  │  Plane          │  │  10.0.0.0/24                        │  │
│  │  172.16.0.0/28  │  │                                     │  │
│  │  (Private)      │  │  Pods: 10.1.0.0/16                  │  │
│  └────────┬────────┘  │  Services: 10.2.0.0/20              │  │
│           │           └──────────────┬──────────────────────┘  │
│           │                          │                          │
│           │              ┌───────────┴───────────┐              │
│           │              │     Cloud NAT         │              │
│           │              │  (Static IP: x.x.x.x) │              │
│           │              └───────────┬───────────┘              │
└───────────┼──────────────────────────┼──────────────────────────┘
            │                          │
      kubectl access              Outbound to
      (public endpoint)           Oracle ADB
```

## Costs

Estimated monthly costs for this setup:

| Resource | Cost |
|----------|------|
| GKE Cluster (management) | Free (one per project) |
| 2x e2-medium nodes | ~$54/month |
| Cloud NAT | ~$1/month + data |
| Static IP | ~$7/month |
| Load Balancer (when deployed) | ~$18/month |
| **Total** | **~$80-100/month** |

## Push Image to GCR

```bash
# Configure Docker for GCR
gcloud auth configure-docker

# Build and push
docker build -t gcr.io/YOUR_PROJECT_ID/oracle-demo:latest ./OracleDemo
docker push gcr.io/YOUR_PROJECT_ID/oracle-demo:latest
```

Or use Artifact Registry (recommended):
```bash
# Enable Artifact Registry API
gcloud services enable artifactregistry.googleapis.com

# Create repository
gcloud artifacts repositories create oracle-demo \
  --repository-format=docker \
  --location=europe-west2

# Configure Docker
gcloud auth configure-docker europe-west2-docker.pkg.dev

# Build and push
docker build -t europe-west2-docker.pkg.dev/YOUR_PROJECT_ID/oracle-demo/oracle-demo:latest ./OracleDemo
docker push europe-west2-docker.pkg.dev/YOUR_PROJECT_ID/oracle-demo/oracle-demo:latest
```

## Deploy Application

```bash
# Update k8s/deployment.yaml with your image
# Then deploy
kubectl apply -k k8s/
```

## Cleanup

```bash
terraform destroy
```

