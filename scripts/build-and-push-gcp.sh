#!/bin/bash
# Build and Push Docker Image to Google Cloud Artifact Registry
#
# Usage:
#   ./scripts/build-and-push-gcp.sh
#
# Required environment variables (or will prompt):
#   GCP_PROJECT_ID  - Your GCP project ID
#
# Optional:
#   GCP_REGION      - Region for Artifact Registry (default: europe-west2)
#   IMAGE_TAG       - Image tag (default: latest)
#   USE_GCR         - Set to "true" to use legacy GCR instead of Artifact Registry

set -e

GCP_PROJECT_ID="solutions-engineering-248511"
GCP_REGION="europe-west2"
IMAGE_TAG="latest"
USE_GCR="false"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${BLUE}[STEP]${NC} $1"; }

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
DOCKERFILE_PATH="$PROJECT_ROOT/OracleDemo"
IMAGE_NAME="oracle-demo"
REPO_NAME="oracle-demo"

# Defaults
GCP_REGION="${GCP_REGION:-europe-west2}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
USE_GCR="${USE_GCR:-false}"

echo "=========================================="
echo "  GCP Container Registry - Build & Push"
echo "=========================================="
echo ""

# Check if Docker is running
if ! docker info > /dev/null 2>&1; then
    log_error "Docker is not running. Please start Docker and try again."
    exit 1
fi

# Check if gcloud is installed
if ! command -v gcloud &> /dev/null; then
    log_error "gcloud CLI is not installed. Please install it first."
    echo "Visit: https://cloud.google.com/sdk/docs/install"
    exit 1
fi

# Get GCP Project ID
if [ -z "$GCP_PROJECT_ID" ]; then
    # Try to get from gcloud config
    GCP_PROJECT_ID=$(gcloud config get-value project 2>/dev/null)
    
    if [ -z "$GCP_PROJECT_ID" ] || [ "$GCP_PROJECT_ID" == "(unset)" ]; then
        echo -e "${YELLOW}Enter your GCP Project ID${NC}"
        read -p "Project ID: " GCP_PROJECT_ID
    else
        echo -e "${YELLOW}Using project from gcloud config: ${GCP_PROJECT_ID}${NC}"
        read -p "Press Enter to confirm or type a different project ID: " NEW_PROJECT_ID
        if [ -n "$NEW_PROJECT_ID" ]; then
            GCP_PROJECT_ID="$NEW_PROJECT_ID"
        fi
    fi
fi

if [ -z "$GCP_PROJECT_ID" ]; then
    log_error "GCP_PROJECT_ID is required"
    exit 1
fi

# Construct image path based on registry type
if [ "$USE_GCR" == "true" ]; then
    # Legacy Google Container Registry
    REGISTRY="gcr.io"
    FULL_IMAGE="${REGISTRY}/${GCP_PROJECT_ID}/${IMAGE_NAME}:${IMAGE_TAG}"
else
    # Google Artifact Registry (recommended)
    REGISTRY="${GCP_REGION}-docker.pkg.dev"
    FULL_IMAGE="${REGISTRY}/${GCP_PROJECT_ID}/${REPO_NAME}/${IMAGE_NAME}:${IMAGE_TAG}"
fi

echo ""
log_info "Configuration:"
echo "  Project:    ${GCP_PROJECT_ID}"
echo "  Region:     ${GCP_REGION}"
echo "  Registry:   ${REGISTRY}"
echo "  Image:      ${FULL_IMAGE}"
echo ""

# Step 1: Authenticate with GCP
log_step "Step 1: Checking GCP authentication..."

# Check if already authenticated
if ! gcloud auth print-identity-token &> /dev/null; then
    log_warn "Not authenticated with GCP. Running gcloud auth login..."
    gcloud auth login
fi

log_info "✓ Authenticated with GCP"
echo ""

# Step 2: Configure Docker for GCP registry
log_step "Step 2: Configuring Docker for GCP registry..."

if [ "$USE_GCR" == "true" ]; then
    gcloud auth configure-docker --quiet
else
    gcloud auth configure-docker ${GCP_REGION}-docker.pkg.dev --quiet
fi

log_info "✓ Docker configured for GCP"
echo ""

# Step 3: Create Artifact Registry repository (if using AR)
if [ "$USE_GCR" != "true" ]; then
    log_step "Step 3: Ensuring Artifact Registry repository exists..."
    
    # Enable Artifact Registry API
    gcloud services enable artifactregistry.googleapis.com --project="$GCP_PROJECT_ID" 2>/dev/null || true
    
    # Check if repository exists
    if ! gcloud artifacts repositories describe "$REPO_NAME" \
        --location="$GCP_REGION" \
        --project="$GCP_PROJECT_ID" &> /dev/null; then
        
        log_info "Creating Artifact Registry repository..."
        gcloud artifacts repositories create "$REPO_NAME" \
            --repository-format=docker \
            --location="$GCP_REGION" \
            --project="$GCP_PROJECT_ID" \
            --description="Oracle Demo application images"
    fi
    
    log_info "✓ Artifact Registry repository ready"
    echo ""
fi

# Step 4: Build and push image using Cloud Build
log_step "Step 4: Building Docker image using Google Cloud Build..."

# Enable Cloud Build API
gcloud services enable cloudbuild.googleapis.com --project="$GCP_PROJECT_ID" 2>/dev/null || true

# Build in the cloud (no local architecture issues)
gcloud builds submit \
    --project="$GCP_PROJECT_ID" \
    --tag="$FULL_IMAGE" \
    "$DOCKERFILE_PATH"

if [ $? -ne 0 ]; then
    log_error "Cloud Build failed"
    exit 1
fi
log_info "✓ Image built and pushed: ${FULL_IMAGE}"
echo ""

# Step 5: Output helpful commands
echo "=========================================="
echo -e "${GREEN}  Build & Push Complete!${NC}"
echo "=========================================="
echo ""
echo "Image: ${FULL_IMAGE}"
echo ""
echo "Next steps:"
echo ""
echo "1. Get GKE credentials:"
echo ""
echo "   gcloud container clusters get-credentials ${CLUSTER_NAME:-oracle-demo-cluster} \\"
echo "     --zone ${GCP_REGION}-a --project ${GCP_PROJECT_ID}"
echo ""
echo "2. Update k8s/deployment.yaml with:"
echo ""
echo "   image: ${FULL_IMAGE}"
echo ""
echo "3. Deploy the application:"
echo ""
echo "   kubectl apply -k k8s/"
echo ""
echo "Note: GKE nodes automatically have permission to pull from"
echo "Artifact Registry in the same project - no imagePullSecrets needed!"
echo ""

