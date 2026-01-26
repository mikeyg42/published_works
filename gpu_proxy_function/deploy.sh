#!/bin/bash
# deploy.sh - Deploy GPU Proxy Cloud Function
#
# CHANGE LOG:
# 2026-01-18: Created for on-demand GPU VM startup
#             - Deploys Cloud Function that proxies to GPU renderer
#             - Starts VM automatically if stopped
#             - Enables pay-per-use GPU rendering
# 2026-01-19: Added CPU-based idle detection for auto-stop
#             - Now queries Cloud Monitoring for CPU utilization
#             - Added /auto-stop endpoint documentation
#
# This function costs ~$0.0000004 per invocation + compute time
# Essentially free compared to GPU costs

set -e

PROJECT_ID="${PROJECT_ID:-resume-page-430800}"
REGION="${REGION:-us-central1}"
FUNCTION_NAME="gpu-renderer-proxy"
# 2026-01-25: Migrated from us-east1-b (L4) to us-east4-a (T4) for 60% cost savings
ZONE="${ZONE:-us-east4-a}"
INSTANCE_NAME="${INSTANCE_NAME:-gpu-renderer-vm}"

echo "========================================"
echo "Deploying GPU Proxy Cloud Function"
echo "========================================"
echo "Project: ${PROJECT_ID}"
echo "Region: ${REGION}"
echo "Function: ${FUNCTION_NAME}"
echo "GPU VM Zone: ${ZONE}"
echo "GPU VM Name: ${INSTANCE_NAME}"
echo ""

# Ensure we're in the right directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

# Check required files
if [ ! -f "main.py" ] || [ ! -f "requirements.txt" ]; then
    echo "ERROR: main.py and requirements.txt must exist in ${SCRIPT_DIR}"
    exit 1
fi

# Enable required APIs
echo "Enabling required APIs..."
gcloud services enable cloudfunctions.googleapis.com --project=${PROJECT_ID} 2>/dev/null || true
gcloud services enable cloudbuild.googleapis.com --project=${PROJECT_ID} 2>/dev/null || true
gcloud services enable monitoring.googleapis.com --project=${PROJECT_ID} 2>/dev/null || true
echo "APIs enabled."
echo ""

# Deploy the function
echo "Deploying Cloud Function..."
gcloud functions deploy ${FUNCTION_NAME} \
    --project=${PROJECT_ID} \
    --region=${REGION} \
    --runtime=python312 \
    --trigger-http \
    --allow-unauthenticated \
    --entry-point=gpu_proxy \
    --timeout=540 \
    --memory=256MB \
    --min-instances=0 \
    --max-instances=10 \
    --set-env-vars="PROJECT_ID=${PROJECT_ID},ZONE=${ZONE},INSTANCE_NAME=${INSTANCE_NAME}" \
    --source=.

echo ""
echo "========================================"
echo "Deployment Complete"
echo "========================================"

# Get the function URL
FUNCTION_URL=$(gcloud functions describe ${FUNCTION_NAME} \
    --project=${PROJECT_ID} \
    --region=${REGION} \
    --format="value(url)" 2>/dev/null || echo "")

if [ -n "$FUNCTION_URL" ]; then
    echo ""
    echo "Function URL: ${FUNCTION_URL}"
    echo ""
    echo "Endpoints:"
    echo "  Health:    ${FUNCTION_URL}/health"
    echo "  Status:    ${FUNCTION_URL}/status"
    echo "  Warmup:    ${FUNCTION_URL}/warmup (POST)"
    echo "  Auto-stop: ${FUNCTION_URL}/auto-stop (POST, called by Cloud Scheduler)"
    echo "  Render:    ${FUNCTION_URL}/render (POST)"
    echo ""
    echo "Test warmup:"
    echo "  curl ${FUNCTION_URL}/warmup"
    echo ""
    echo "Update frontend environment.prod.ts:"
    echo "  gpuRendererUrl: '${FUNCTION_URL}'"
    echo ""

    # Save deployment info
    cat > deployment-info.txt << EOF
# GPU Proxy Function Deployment Info
# Generated: $(date)

FUNCTION_NAME=${FUNCTION_NAME}
FUNCTION_URL=${FUNCTION_URL}
PROJECT_ID=${PROJECT_ID}
REGION=${REGION}
GPU_VM_ZONE=${ZONE}
GPU_VM_NAME=${INSTANCE_NAME}

# Test commands:
# curl ${FUNCTION_URL}/health
# curl ${FUNCTION_URL}/warmup
# curl -X POST ${FUNCTION_URL}/render -H "Content-Type: application/json" -d '{...}'
EOF
    echo "Deployment info saved to: deployment-info.txt"
else
    echo "WARNING: Could not retrieve function URL"
fi

echo ""
