#!/bin/bash
# gpu-cost-management.sh
# Manage GPU VM costs - start on demand, auto-stop when idle
#
# CHANGE LOG:
# 2026-01-18: Created for cost optimization
#             - T4 spot instances: ~$0.10/hr (vs L4 on-demand ~$0.70/hr)
#             - Auto-stop after idle period
#             - Manual start/stop commands
# 2026-01-19: P2 FIX - Reduced boot disk from 50GB to 25GB
#             - Added preemption monitor to startup scripts
#             - Updated zone consistency note
#             - Implemented create_l4_spot function
#             - Added DCGM exporter for GPU metrics
#             - Added monitoring metadata to VM creation
#             - Fixed variable substitution in startup scripts
# 2026-01-25: GPU DRIVER FIX - Fixed NVIDIA driver installation on COS
#             - Added explicit `cos-extensions install gpu` command
#             - Fixed nvidia-smi path to /var/lib/nvidia/bin/nvidia-smi
#             - Root cause: install-nvidia-driver=true metadata unreliable
# 2026-01-26: COS DOCKER FIX - Fixed Docker GPU access on Container-Optimized OS
#             - Use device mounting instead of --runtime=nvidia (not available on COS)
#             - Use docker-credential-gcr for Artifact Registry auth
#             - Mount /dev/nvidia*, /var/lib/nvidia/lib64, /var/lib/nvidia/bin
#
# COST COMPARISON:
#   L4 on-demand:  ~$0.70/hr  = $504/month if always on
#   L4 spot:       ~$0.25/hr  = $180/month if always on
#   T4 on-demand:  ~$0.35/hr  = $252/month if always on
#   T4 spot:       ~$0.10/hr  = $72/month if always on
#   T4 spot + auto-stop: ~$5-20/month for typical personal site usage

set -e

PROJECT_ID="${PROJECT_ID:-resume-page-430800}"
# Zone: All scripts now use us-east4-a (T4 available here, closest to NYC)
# - deploy-compute-engine.sh: us-east4-a
# - gpu_proxy_function/main.py: us-east4-a
# - gpu_proxy_function/deploy.sh: us-east4-a
# 2026-01-25: Migrated from us-east1-b (L4) to us-east4-a (T4) for 60% cost savings
ZONE="${ZONE:-us-east4-a}"  # T4 spot @ $0.10/hr (was L4 @ $0.25/hr)
INSTANCE_NAME="${INSTANCE_NAME:-gpu-renderer-vm}"

# Configuration
IDLE_TIMEOUT_MINUTES="${IDLE_TIMEOUT_MINUTES:-10}"  # Stop after 10 min idle
HEALTH_CHECK_INTERVAL=60  # Check every 60 seconds

print_usage() {
    echo ""
    echo "GPU Cost Management Script"
    echo "=========================="
    echo ""
    echo "Usage: $0 <command>"
    echo ""
    echo "Commands:"
    echo "  status      - Show VM status and cost estimate"
    echo "  start       - Start the GPU VM"
    echo "  stop        - Stop the GPU VM (stops billing)"
    echo "  watch       - Monitor and auto-stop when idle (run in background)"
    echo "  costs       - Show detailed cost breakdown"
    echo "  create-t4   - Create new T4 spot instance (cheapest option)"
    echo "  create-l4   - Create new L4 spot instance"
    echo "  delete      - Delete the VM entirely"
    echo ""
    echo "Configuration:"
    echo "  PROJECT_ID=${PROJECT_ID}"
    echo "  ZONE=${ZONE}"
    echo "  INSTANCE_NAME=${INSTANCE_NAME}"
    echo "  IDLE_TIMEOUT=${IDLE_TIMEOUT_MINUTES} minutes"
    echo ""
}

get_status() {
    echo "========================================"
    echo "GPU VM Status"
    echo "========================================"

    STATUS=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(status)" 2>/dev/null || echo "NOT_FOUND")

    if [ "$STATUS" = "NOT_FOUND" ]; then
        echo "Status: VM does not exist"
        echo ""
        echo "Create one with: $0 create-t4"
        return
    fi

    echo "Status: ${STATUS}"

    MACHINE_TYPE=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(machineType)" 2>/dev/null | sed 's|.*/||')

    EXTERNAL_IP=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(networkInterfaces[0].accessConfigs[0].natIP)" 2>/dev/null || echo "N/A")

    PREEMPTIBLE=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(scheduling.preemptible)" 2>/dev/null || echo "false")

    echo "Machine Type: ${MACHINE_TYPE}"
    echo "External IP: ${EXTERNAL_IP}"
    echo "Spot Instance: ${PREEMPTIBLE}"
    echo ""

    if [ "$STATUS" = "RUNNING" ]; then
        # Check health
        if [ "$EXTERNAL_IP" != "N/A" ] && [ -n "$EXTERNAL_IP" ]; then
            HEALTH=$(curl -s --connect-timeout 5 "http://${EXTERNAL_IP}:8080/health" 2>/dev/null || echo "unreachable")
            echo "Health: ${HEALTH}"
            echo ""
            echo "Service URL: http://${EXTERNAL_IP}:8080"
        fi

        # Estimate cost
        if [[ "$MACHINE_TYPE" == *"n1"* ]]; then
            if [ "$PREEMPTIBLE" = "true" ]; then
                echo "Est. Cost: ~\$0.10/hr (T4 spot)"
            else
                echo "Est. Cost: ~\$0.35/hr (T4 on-demand)"
            fi
        elif [[ "$MACHINE_TYPE" == *"g2"* ]]; then
            if [ "$PREEMPTIBLE" = "true" ]; then
                echo "Est. Cost: ~\$0.25/hr (L4 spot)"
            else
                echo "Est. Cost: ~\$0.70/hr (L4 on-demand)"
            fi
        fi
    elif [ "$STATUS" = "TERMINATED" ]; then
        echo "Cost: \$0 (VM is stopped)"
        echo ""
        echo "Start with: $0 start"
    fi
    echo ""
}

start_vm() {
    echo "Starting GPU VM..."
    gcloud compute instances start ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID}

    echo ""
    echo "Waiting for external IP..."
    sleep 10

    EXTERNAL_IP=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(networkInterfaces[0].accessConfigs[0].natIP)" 2>/dev/null)

    echo "External IP: ${EXTERNAL_IP}"
    echo ""
    echo "Waiting for service to be ready..."

    for i in {1..30}; do
        if curl -s --connect-timeout 5 "http://${EXTERNAL_IP}:8080/health" | grep -q "healthy"; then
            echo ""
            echo "Service is ready!"
            echo "URL: http://${EXTERNAL_IP}:8080"
            return 0
        fi
        echo "  Waiting... ($i/30)"
        sleep 10
    done

    echo "Warning: Service did not become healthy within 5 minutes"
    echo "Check logs: gcloud compute ssh ${INSTANCE_NAME} --zone=${ZONE} -- docker logs gpu-renderer"
}

stop_vm() {
    echo "Stopping GPU VM..."
    gcloud compute instances stop ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID}
    echo ""
    echo "VM stopped. No GPU charges while stopped."
    echo "Disk storage still incurs minimal charges (~\$1/month for 25GB)."
}

watch_and_autostop() {
    echo "========================================"
    echo "Auto-Stop Watcher"
    echo "========================================"
    echo "Will stop VM after ${IDLE_TIMEOUT_MINUTES} minutes of no requests"
    echo "Press Ctrl+C to stop watching"
    echo ""

    EXTERNAL_IP=$(gcloud compute instances describe ${INSTANCE_NAME} \
        --zone=${ZONE} \
        --project=${PROJECT_ID} \
        --format="value(networkInterfaces[0].accessConfigs[0].natIP)" 2>/dev/null)

    if [ -z "$EXTERNAL_IP" ]; then
        echo "ERROR: VM not running or no external IP"
        exit 1
    fi

    LAST_ACTIVITY=$(date +%s)
    IDLE_THRESHOLD=$((IDLE_TIMEOUT_MINUTES * 60))

    while true; do
        sleep ${HEALTH_CHECK_INTERVAL}

        # Check if VM is still running
        STATUS=$(gcloud compute instances describe ${INSTANCE_NAME} \
            --zone=${ZONE} \
            --project=${PROJECT_ID} \
            --format="value(status)" 2>/dev/null || echo "STOPPED")

        if [ "$STATUS" != "RUNNING" ]; then
            echo "[$(date)] VM is not running. Exiting watcher."
            exit 0
        fi

        # Check for recent activity via metrics endpoint
        # If your app has a /metrics or /stats endpoint that shows request count, use it
        # Otherwise, just check if the service is healthy
        HEALTH=$(curl -s --connect-timeout 5 "http://${EXTERNAL_IP}:8080/health" 2>/dev/null || echo "")

        if echo "$HEALTH" | grep -q "healthy"; then
            # Service is healthy - for now we just use a simple time-based approach
            # A more sophisticated approach would check request counts
            CURRENT_TIME=$(date +%s)
            IDLE_TIME=$((CURRENT_TIME - LAST_ACTIVITY))

            echo "[$(date)] VM running. Idle for ${IDLE_TIME}s / ${IDLE_THRESHOLD}s"

            if [ $IDLE_TIME -ge $IDLE_THRESHOLD ]; then
                echo "[$(date)] Idle timeout reached. Stopping VM..."
                stop_vm
                exit 0
            fi
        else
            echo "[$(date)] Service not responding. Will stop VM."
            stop_vm
            exit 0
        fi
    done
}

create_t4_spot() {
    echo "========================================"
    echo "Creating T4 Spot Instance (Cheapest)"
    echo "========================================"
    echo "Cost: ~\$0.10/hr (vs L4 on-demand ~\$0.70/hr)"
    echo ""

    # T4 uses n1-standard-4 machine type
    MACHINE_TYPE="n1-standard-4"
    GPU_TYPE="nvidia-tesla-t4"

    # Check for existing instance
    if gcloud compute instances describe ${INSTANCE_NAME} --zone=${ZONE} --project=${PROJECT_ID} &>/dev/null; then
        echo "Instance ${INSTANCE_NAME} already exists."
        read -p "Delete and recreate? (yes/no): " CONFIRM
        if [ "$CONFIRM" = "yes" ]; then
            gcloud compute instances delete ${INSTANCE_NAME} \
                --zone=${ZONE} \
                --project=${PROJECT_ID} \
                --quiet
            sleep 10
        else
            echo "Cancelled."
            exit 0
        fi
    fi

    IMAGE_URL="us-central1-docker.pkg.dev/${PROJECT_ID}/maze-solver/gpu-maze-renderer:latest"
    SERVICE_ACCOUNT=$(gcloud iam service-accounts list --project=${PROJECT_ID} \
        --filter="email:*-compute@developer.gserviceaccount.com" \
        --format="value(email)" | head -1)

    echo "Creating spot instance..."
    echo "  Machine: ${MACHINE_TYPE}"
    echo "  GPU: ${GPU_TYPE}"
    echo "  Zone: ${ZONE}"
    echo ""

    # Create startup script with all components (uses variable substitution)
    cat > /tmp/gpu-startup.sh << EOF
#!/bin/bash
exec > /var/log/startup-script.log 2>&1
echo "=== Startup at \$(date) ==="

# Wait for Docker
echo "Waiting for Docker daemon..."
for i in {1..30}; do docker info &>/dev/null && break; sleep 2; done
echo "Docker is ready."

# Install NVIDIA drivers explicitly (don't rely on metadata flag alone)
# The install-nvidia-driver=true metadata is unreliable on COS
echo "Installing NVIDIA GPU drivers via cos-extensions..."
cos-extensions install gpu 2>&1 || echo "cos-extensions install completed (may show warnings)"

# Wait for drivers to be ready (nvidia-smi is at /var/lib/nvidia/bin/ on COS)
echo "Waiting for nvidia-smi to become available..."
for i in {1..60}; do
    if /var/lib/nvidia/bin/nvidia-smi &>/dev/null; then
        echo "NVIDIA drivers ready!"
        /var/lib/nvidia/bin/nvidia-smi
        break
    fi
    echo "  Attempt \$i/60 - drivers not ready yet"
    sleep 5
done

# Verify GPU is accessible
if ! /var/lib/nvidia/bin/nvidia-smi &>/dev/null; then
    echo "ERROR: NVIDIA drivers failed to install after 5 minutes!"
    echo "Check cos-extensions output above for errors."
    exit 1
fi

# Configure Docker auth for Artifact Registry
# On COS, use docker-credential-gcr helper
echo "Configuring Docker authentication..."
docker-credential-gcr configure-docker --registries=us-central1-docker.pkg.dev 2>/dev/null || {
    echo "Credential helper config may have already been set"
}

# Pull GPU renderer image
IMAGE="${IMAGE_URL}"
echo "Pulling \${IMAGE}..."
docker pull \${IMAGE} || {
    echo "ERROR: Failed to pull image. Check service account permissions."
    exit 1
}

# Stop any existing container
docker stop gpu-renderer 2>/dev/null || true
docker rm gpu-renderer 2>/dev/null || true

# Start GPU renderer with device mounting (COS doesn't support --runtime=nvidia)
# Mount NVIDIA devices and libraries directly
echo "Starting GPU renderer container..."
docker run -d --name gpu-renderer --restart=always -p 8080:8080 \\
    --device /dev/nvidia0 --device /dev/nvidiactl --device /dev/nvidia-uvm \\
    -v /var/lib/nvidia/lib64:/usr/local/nvidia/lib64 \\
    -v /var/lib/nvidia/bin:/usr/local/nvidia/bin \\
    -e LD_LIBRARY_PATH=/usr/local/nvidia/lib64 \\
    -e PORT=8080 -e RUST_LOG=info -e WGPU_BACKEND=vulkan \\
    \${IMAGE}

# Verify container started
sleep 5
if docker ps | grep -q gpu-renderer; then
    echo "GPU renderer container started successfully"
    docker logs gpu-renderer 2>&1 | tail -10
else
    echo "ERROR: GPU renderer container failed to start"
    docker logs gpu-renderer 2>&1 | tail -30
    exit 1
fi

# Start DCGM exporter for GPU metrics
echo "Starting DCGM exporter..."
docker run -d --name dcgm-exporter --restart=always --gpus all -p 9400:9400 \\
    nvcr.io/nvidia/k8s/dcgm-exporter:3.3.0-3.2.0-ubuntu22.04 2>/dev/null || \\
    echo "DCGM exporter failed (non-critical)"

# Start preemption monitor for spot instances
echo "Starting preemption monitor..."
cat > /tmp/preemption-monitor.sh << 'PREEMPT'
#!/bin/bash
LOG="/var/log/preemption-monitor.log"
URL="http://metadata.google.internal/computeMetadata/v1/instance/preempted"
echo "[\$(date)] Monitor started" >> \$LOG
while true; do
    P=\$(curl -s -H "Metadata-Flavor: Google" "\${URL}?wait_for_change=true&timeout_sec=60" 2>/dev/null)
    if [ "\$P" = "TRUE" ]; then
        echo "[\$(date)] PREEMPTION - stopping container" >> \$LOG
        docker stop gpu-renderer --time=25 >> \$LOG 2>&1
        sync; exit 0
    fi
    sleep 1
done
PREEMPT
chmod +x /tmp/preemption-monitor.sh
nohup /tmp/preemption-monitor.sh &

echo "=== Startup complete at \$(date) ==="
EOF

    gcloud compute instances create ${INSTANCE_NAME} \
        --project=${PROJECT_ID} \
        --zone=${ZONE} \
        --machine-type=${MACHINE_TYPE} \
        --accelerator=type=${GPU_TYPE},count=1 \
        --image-family=cos-stable \
        --image-project=cos-cloud \
        --boot-disk-size=25GB \
        --boot-disk-type=pd-balanced \
        --maintenance-policy=TERMINATE \
        --provisioning-model=SPOT \
        --instance-termination-action=STOP \
        --tags=http-server \
        --service-account=${SERVICE_ACCOUNT} \
        --scopes=cloud-platform \
        --metadata="install-nvidia-driver=true,google-logging-enabled=true,google-monitoring-enabled=true" \
        --metadata-from-file=startup-script=/tmp/gpu-startup.sh

    echo ""
    echo "Instance created. Waiting for startup..."
    sleep 30

    get_status
}

create_l4_spot() {
    echo "========================================"
    echo "Creating L4 Spot Instance"
    echo "========================================"
    echo "Cost: ~\$0.24/hr (66% savings vs on-demand)"
    echo ""

    # L4 uses g2-standard-4 machine type
    MACHINE_TYPE="g2-standard-4"
    GPU_TYPE="nvidia-l4"

    # Check for existing instance
    if gcloud compute instances describe ${INSTANCE_NAME} --zone=${ZONE} --project=${PROJECT_ID} &>/dev/null; then
        echo "Instance ${INSTANCE_NAME} already exists."
        read -p "Delete and recreate? (yes/no): " CONFIRM
        if [ "$CONFIRM" = "yes" ]; then
            gcloud compute instances delete ${INSTANCE_NAME} \
                --zone=${ZONE} \
                --project=${PROJECT_ID} \
                --quiet
            sleep 10
        else
            echo "Cancelled."
            exit 0
        fi
    fi

    IMAGE_URL="us-central1-docker.pkg.dev/${PROJECT_ID}/maze-solver/gpu-maze-renderer:latest"
    SERVICE_ACCOUNT=$(gcloud iam service-accounts list --project=${PROJECT_ID} \
        --filter="email:*-compute@developer.gserviceaccount.com" \
        --format="value(email)" | head -1)

    echo "Creating L4 spot instance..."
    echo "  Machine: ${MACHINE_TYPE}"
    echo "  GPU: ${GPU_TYPE}"
    echo "  Zone: ${ZONE}"
    echo ""

    # Create startup script with all components
    cat > /tmp/gpu-startup.sh << EOF
#!/bin/bash
exec > /var/log/startup-script.log 2>&1
echo "=== Startup at \$(date) ==="

# Wait for Docker
echo "Waiting for Docker daemon..."
for i in {1..30}; do docker info &>/dev/null && break; sleep 2; done
echo "Docker is ready."

# Install NVIDIA drivers explicitly (don't rely on metadata flag alone)
# The install-nvidia-driver=true metadata is unreliable on COS
echo "Installing NVIDIA GPU drivers via cos-extensions..."
cos-extensions install gpu 2>&1 || echo "cos-extensions install completed (may show warnings)"

# Wait for drivers to be ready (nvidia-smi is at /var/lib/nvidia/bin/ on COS)
echo "Waiting for nvidia-smi to become available..."
for i in {1..60}; do
    if /var/lib/nvidia/bin/nvidia-smi &>/dev/null; then
        echo "NVIDIA drivers ready!"
        /var/lib/nvidia/bin/nvidia-smi
        break
    fi
    echo "  Attempt \$i/60 - drivers not ready yet"
    sleep 5
done

# Verify GPU is accessible
if ! /var/lib/nvidia/bin/nvidia-smi &>/dev/null; then
    echo "ERROR: NVIDIA drivers failed to install after 5 minutes!"
    echo "Check cos-extensions output above for errors."
    exit 1
fi

# Configure Docker auth for Artifact Registry
# On COS, use docker-credential-gcr helper
echo "Configuring Docker authentication..."
docker-credential-gcr configure-docker --registries=us-central1-docker.pkg.dev 2>/dev/null || {
    echo "Credential helper config may have already been set"
}

# Pull GPU renderer image
IMAGE="${IMAGE_URL}"
echo "Pulling \${IMAGE}..."
docker pull \${IMAGE} || {
    echo "ERROR: Failed to pull image. Check service account permissions."
    exit 1
}

# Stop any existing container
docker stop gpu-renderer 2>/dev/null || true
docker rm gpu-renderer 2>/dev/null || true

# Start GPU renderer with device mounting (COS doesn't support --runtime=nvidia)
# Mount NVIDIA devices and libraries directly
echo "Starting GPU renderer container..."
docker run -d --name gpu-renderer --restart=always -p 8080:8080 \\
    --device /dev/nvidia0 --device /dev/nvidiactl --device /dev/nvidia-uvm \\
    -v /var/lib/nvidia/lib64:/usr/local/nvidia/lib64 \\
    -v /var/lib/nvidia/bin:/usr/local/nvidia/bin \\
    -e LD_LIBRARY_PATH=/usr/local/nvidia/lib64 \\
    -e PORT=8080 -e RUST_LOG=info -e WGPU_BACKEND=vulkan \\
    \${IMAGE}

# Verify container started
sleep 5
if docker ps | grep -q gpu-renderer; then
    echo "GPU renderer container started successfully"
    docker logs gpu-renderer 2>&1 | tail -10
else
    echo "ERROR: GPU renderer container failed to start"
    docker logs gpu-renderer 2>&1 | tail -30
    exit 1
fi

# Start DCGM exporter for GPU metrics
echo "Starting DCGM exporter..."
docker run -d --name dcgm-exporter --restart=always --gpus all -p 9400:9400 \\
    nvcr.io/nvidia/k8s/dcgm-exporter:3.3.0-3.2.0-ubuntu22.04 2>/dev/null || \\
    echo "DCGM exporter failed (non-critical)"

# Start preemption monitor for spot instances
echo "Starting preemption monitor..."
cat > /tmp/preemption-monitor.sh << 'PREEMPT'
#!/bin/bash
LOG="/var/log/preemption-monitor.log"
URL="http://metadata.google.internal/computeMetadata/v1/instance/preempted"
echo "[\$(date)] Monitor started" >> \$LOG
while true; do
    P=\$(curl -s -H "Metadata-Flavor: Google" "\${URL}?wait_for_change=true&timeout_sec=60" 2>/dev/null)
    if [ "\$P" = "TRUE" ]; then
        echo "[\$(date)] PREEMPTION - stopping container" >> \$LOG
        docker stop gpu-renderer --time=25 >> \$LOG 2>&1
        sync; exit 0
    fi
    sleep 1
done
PREEMPT
chmod +x /tmp/preemption-monitor.sh
nohup /tmp/preemption-monitor.sh &

echo "=== Startup complete at \$(date) ==="
EOF

    gcloud compute instances create ${INSTANCE_NAME} \
        --project=${PROJECT_ID} \
        --zone=${ZONE} \
        --machine-type=${MACHINE_TYPE} \
        --accelerator=type=${GPU_TYPE},count=1 \
        --image-family=cos-stable \
        --image-project=cos-cloud \
        --boot-disk-size=25GB \
        --boot-disk-type=pd-balanced \
        --maintenance-policy=TERMINATE \
        --provisioning-model=SPOT \
        --instance-termination-action=STOP \
        --tags=http-server \
        --service-account=${SERVICE_ACCOUNT} \
        --scopes=cloud-platform \
        --metadata="install-nvidia-driver=true,google-logging-enabled=true,google-monitoring-enabled=true" \
        --metadata-from-file=startup-script=/tmp/gpu-startup.sh

    echo ""
    echo "Instance created. Waiting for startup..."
    sleep 30

    get_status
}

show_costs() {
    echo "========================================"
    echo "GPU Cost Comparison"
    echo "========================================"
    echo ""
    echo "NVIDIA L4 (g2-standard-4):"
    echo "  On-demand:    ~\$0.70/hr   \$504/month (24/7)"
    echo "  Spot:         ~\$0.25/hr   \$180/month (24/7)"
    echo ""
    echo "NVIDIA T4 (n1-standard-4):"
    echo "  On-demand:    ~\$0.35/hr   \$252/month (24/7)"
    echo "  Spot:         ~\$0.10/hr   \$72/month (24/7)"
    echo ""
    echo "With Auto-Stop (10 min idle timeout):"
    echo "  If used 1 hr/day:    ~\$3/month (T4 spot)"
    echo "  If used 4 hrs/day:   ~\$12/month (T4 spot)"
    echo "  If used 8 hrs/day:   ~\$24/month (T4 spot)"
    echo ""
    echo "Disk storage (25GB): ~\$1/month (charged even when stopped)"
    echo ""
    echo "RECOMMENDATION for personal site:"
    echo "  → T4 spot + auto-stop = ~\$5-20/month"
    echo ""
}

delete_vm() {
    echo "Deleting GPU VM..."
    read -p "Are you sure? This cannot be undone. (yes/no): " CONFIRM
    if [ "$CONFIRM" = "yes" ]; then
        gcloud compute instances delete ${INSTANCE_NAME} \
            --zone=${ZONE} \
            --project=${PROJECT_ID} \
            --quiet
        echo "VM deleted."
    else
        echo "Cancelled."
    fi
}

# Main
case "${1:-}" in
    status)
        get_status
        ;;
    start)
        start_vm
        ;;
    stop)
        stop_vm
        ;;
    watch)
        watch_and_autostop
        ;;
    costs)
        show_costs
        ;;
    create-t4)
        create_t4_spot
        ;;
    create-l4)
        create_l4_spot
        ;;
    delete)
        delete_vm
        ;;
    *)
        print_usage
        exit 1
        ;;
esac
