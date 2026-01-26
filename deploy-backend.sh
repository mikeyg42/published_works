#!/bin/bash

# Backend Maze Solver Deployment Script for Google Cloud Run
# This script builds and deploys the FastAPI backend with Rust solver to Google Cloud Run
#
# CHANGE LOG:
# 2026-01-10: RALPH[myj:13] Fixed maze generator missing in Docker image
#             - Root cause: .dockerignore was excluding dist/ and node_modules/
#             - Solution: Added exceptions for backend/maze_generation_ts/{dist,node_modules}/
#             - This ensures the compiled TypeScript maze generator is included in production
#
# 2025-12-14: Redis Cloud Production Configuration
#             - Configure redis-cloud-url secret with full connection string
#             - Connection string: redis://default:PASSWORD@HOST:PORT/0 (non-SSL)
#             - Enable REDISEARCH_ENABLED=true for RediSearch module
#             - Verified connection: Redis 8.2.1 with RediSearch and RedisJSON modules
#             - Successfully deployed with maze pool and rate limiting features
#
# 2025-12-11: CRITICAL ARCHITECTURAL FIX - Resolved Cloud Run revision collision
#             ROOT CAUSE: Using :latest tag caused identical YAML, Cloud Run reused failed revisions
#             SOLUTION: Use image digests instead of :latest to force new revision creation
#
#             Changes made:
#             - Get image digest after docker push (Step 4.5)
#             - Use IMAGE_DIGEST in YAML instead of IMAGE_TAG (:latest)
#             - Add failed revision cleanup before deployment (Step 5.5)
#             - Update requirements.txt: redis>=6.0 -> redis>=7.0.0 (Redis 8.X support)
#             - Fix import: index_definition (lowercase) for redis-py 7.x compatibility
#             - Add --no-cache to docker build for clean rebuilds
#
#             This ensures every deployment creates a NEW revision, preventing stuck deployments.

set -e

PROJECT_ID="${PROJECT_ID:-resume-page-430800}"
REGION="${REGION:-us-central1}"
SERVICE_NAME="${SERVICE_NAME:-maze-solver-backend}"
IMAGE_NAME="maze-solver-backend"
ARTIFACT_REGISTRY_LOCATION="${REGION}"
REPOSITORY_NAME="maze-solver"

echo "🚀 Starting Backend Maze Solver Deployment"
echo "Project ID: ${PROJECT_ID}"
echo "Region: ${REGION}"
echo "Service: ${SERVICE_NAME}"
echo "Repository: ${REPOSITORY_NAME}"

# Step 1: Enable required APIs
echo "🔧 Enabling required Google Cloud APIs..."
gcloud services enable \
    run.googleapis.com \
    cloudbuild.googleapis.com \
    artifactregistry.googleapis.com \
    --project=${PROJECT_ID}

# Step 2: Create Artifact Registry repository if it doesn't exist
echo "📦 Setting up Artifact Registry..."
gcloud artifacts repositories describe ${REPOSITORY_NAME} \
    --location=${ARTIFACT_REGISTRY_LOCATION} \
    --project=${PROJECT_ID} 2>/dev/null || \
gcloud artifacts repositories create ${REPOSITORY_NAME} \
    --repository-format=docker \
    --location=${ARTIFACT_REGISTRY_LOCATION} \
    --description="Maze solver application images" \
    --project=${PROJECT_ID}

# Configure Docker to use Artifact Registry
gcloud auth configure-docker ${ARTIFACT_REGISTRY_LOCATION}-docker.pkg.dev --quiet

# Step 3: Build Docker image
IMAGE_TAG="${ARTIFACT_REGISTRY_LOCATION}-docker.pkg.dev/${PROJECT_ID}/${REPOSITORY_NAME}/${IMAGE_NAME}:latest"
echo "🏗️ Building Docker image: ${IMAGE_TAG}"
docker build --no-cache -t ${IMAGE_TAG} -f Dockerfile .

# Step 4: Push to Artifact Registry
echo "⬆️ Pushing image to Artifact Registry..."
docker push ${IMAGE_TAG}

# Step 4.5: Get image digest to force new Cloud Run revision
echo "📋 Getting image digest..."
IMAGE_DIGEST=$(docker inspect --format='{{index .RepoDigests 0}}' ${IMAGE_TAG})
echo "✅ Image digest: ${IMAGE_DIGEST}"

# Step 5: Create Cloud Run service YAML config
echo "🔧 Creating Cloud Run deployment configuration..."
cat > cloud-run-backend.yaml <<EOF
apiVersion: serving.knative.dev/v1
kind: Service
metadata:
  name: ${SERVICE_NAME}
  annotations:
    run.googleapis.com/ingress: all
    run.googleapis.com/launch-stage: BETA
spec:
  template:
    metadata:
      annotations:
        autoscaling.knative.dev/minScale: '0'
        autoscaling.knative.dev/maxScale: '10'
        run.googleapis.com/cpu-throttling: 'false'
        run.googleapis.com/execution-environment: gen2
        run.googleapis.com/startup-cpu-boost: 'true'
    spec:
      containerConcurrency: 80
      timeoutSeconds: 300
      containers:
      - image: ${IMAGE_DIGEST}
        ports:
        - name: http1
          containerPort: 8080
        env:
        - name: ENVIRONMENT
          value: production
        - name: CORS_ORIGINS
          value: https://michaelglendinning.com,https://www.michaelglendinning.com
        - name: CPU_LIMIT
          value: '8'
        - name: REDISEARCH_ENABLED
          value: 'true'
        - name: REDIS_URL
          valueFrom:
            secretKeyRef:
              name: redis-cloud-url
              key: latest
        resources:
          limits:
            cpu: '8'
            memory: 16Gi
          requests:
            cpu: '4'
            memory: 8Gi
EOF

# Step 5.5: Clean up failed revisions if any exist
echo "🧹 Checking for failed revisions..."
FAILED_REVISIONS=$(gcloud run revisions list \
    --service=${SERVICE_NAME} \
    --region=${REGION} \
    --project=${PROJECT_ID} \
    --filter="status.conditions.status:False" \
    --format="value(metadata.name)" \
    2>/dev/null || echo "")

if [ -n "$FAILED_REVISIONS" ]; then
    echo "Found failed revisions, cleaning up..."
    for REVISION in $FAILED_REVISIONS; do
        echo "  Attempting to delete: $REVISION"
        gcloud run revisions delete $REVISION \
            --region=${REGION} \
            --project=${PROJECT_ID} \
            --quiet 2>/dev/null || echo "    (Unable to delete $REVISION - may be latest revision)"
    done
else
    echo "✅ No failed revisions to clean up"
fi

# Step 6: Deploy to Cloud Run
echo "🚀 Deploying to Cloud Run..."
gcloud run services replace cloud-run-backend.yaml \
    --region=${REGION} \
    --project=${PROJECT_ID} \
    --platform=managed

# Step 7: Allow unauthenticated access
echo "🔓 Setting up access permissions..."
gcloud run services add-iam-policy-binding ${SERVICE_NAME} \
    --region=${REGION} \
    --project=${PROJECT_ID} \
    --member="allUsers" \
    --role="roles/run.invoker"

# Step 8: Get service URL
echo "✅ Deployment complete!"
SERVICE_URL=$(gcloud run services describe ${SERVICE_NAME} \
    --region=${REGION} \
    --project=${PROJECT_ID} \
    --format="value(status.url)")

echo ""
echo "🎉 Backend Maze Solver deployed successfully!"
echo "Service URL: ${SERVICE_URL}"
echo ""
echo "Test endpoints:"
echo "Health check: ${SERVICE_URL}/health"
echo "WebSocket: ${SERVICE_URL}/api/maze-solver (wss://)"
echo "REST API: ${SERVICE_URL}/api/rest/maze-solver (POST)"
echo ""
echo "📋 Deployment Configuration:"
echo "- CPU: 4-8 cores"
echo "- Memory: 8-16 GB"
echo "- Timeout: 300 seconds (5 minutes)"
echo "- Auto-scaling: 0-10 instances"
echo "- Concurrency: 80 requests per instance"
echo "- Startup CPU boost: enabled"
echo ""
echo "✅ Redis Cloud configured with RediSearch enabled"
echo "   Host: redis-15212.c124.us-central1-1.gce.cloud.redislabs.com:15212"
echo "   Modules: RediSearch, RedisJSON"

# Clean up temp file
rm -f cloud-run-backend.yaml
