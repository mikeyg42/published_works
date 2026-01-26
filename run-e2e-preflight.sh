#!/bin/bash
#
# run-e2e-preflight.sh - Unified Pre-flight Check & E2E Test Runner
#
# Purpose: Ensure all services are healthy and in sync before running E2E tests
# Created: 2025-12-25
# Updated: 2025-12-25 - Initial version with 6-stage verification
#
# WHAT THIS SCRIPT DOES:
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# 1. CLEANUP      - Kill any processes lingering on ports 4200/8000
# 2. CLOUD_RUN    - Verify backend is deployed and healthy
# 3. GCE_GPU      - Verify GPU renderer VM is running and healthy
# 4. LOCAL_SERVERS- Start local dev servers (frontend on 4200)
# 5. READINESS    - Wait for all servers to be fully ready
# 6. E2E_TESTS    - Run Playwright tests with failure diagnosis
#
# Usage:
#   ./run-e2e-preflight.sh              # Full pre-flight + tests
#   ./run-e2e-preflight.sh --skip-local # Skip local servers (use deployed)
#   ./run-e2e-preflight.sh --headed     # Run tests with visible browser
#   ./run-e2e-preflight.sh --check-only # Only check services, no tests
#
# Exit codes:
#   0 - All checks passed and tests passed
#   1 - Pre-flight check failed or tests failed
#
# RALPH LOOP USAGE:
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# /ralph-loop "Fix the maze rendering pipeline:
#   1. Run ./run-e2e-preflight.sh
#   2. If exit code is 1, read /tmp/e2e-maze-results.json
#   3. Check 'failure_point' to identify which stage failed
#   4. Fix the identified issue
#   5. Repeat until exit code is 0
#   6. Output <promise>E2E TESTS PASS</promise> when all tests pass
# " --max-iterations 30
#

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Configuration
CLOUD_RUN_URL="https://maze-solver-backend-349144859836.us-central1.run.app"
# 2026-01-25: Switched to Cloud Function proxy for stable endpoint
# The proxy auto-starts the VM if terminated and queries current IP dynamically
# This eliminates the need to update IPs after spot instance preemption/restart
GCE_GPU_URL="https://us-central1-resume-page-430800.cloudfunctions.net/gpu-renderer-proxy"
GCE_VM_NAME="gpu-renderer-vm"
GCE_VM_ZONE="us-east4-a"
FRONTEND_PORT=4200
BACKEND_PORT=8000
FRONTEND_URL="https://localhost:${FRONTEND_PORT}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m'

# Parse arguments
SKIP_LOCAL=false
HEADED=""
CHECK_ONLY=false
while [[ $# -gt 0 ]]; do
    case $1 in
        --skip-local)
            SKIP_LOCAL=true
            shift
            ;;
        --headed)
            HEADED="--headed"
            shift
            ;;
        --check-only)
            CHECK_ONLY=true
            shift
            ;;
        *)
            shift
            ;;
    esac
done

# Helper functions
print_header() {
    echo ""
    echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BLUE}  $1${NC}"
    echo -e "${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

print_step() {
    echo -e "${YELLOW}► $1${NC}"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_info() {
    echo -e "${CYAN}ℹ $1${NC}"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 1: PORT CLEANUP
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
cleanup_ports() {
    print_header "STAGE 1: PORT CLEANUP"

    print_step "Checking for processes on port $FRONTEND_PORT (frontend)..."
    FRONTEND_PID=$(lsof -ti:$FRONTEND_PORT 2>/dev/null || true)
    if [ -n "$FRONTEND_PID" ]; then
        print_info "Found process(es) on port $FRONTEND_PORT: $FRONTEND_PID"
        echo "$FRONTEND_PID" | xargs -r kill -9 2>/dev/null || true
        sleep 1
        print_success "Killed processes on port $FRONTEND_PORT"
    else
        print_success "Port $FRONTEND_PORT is clear"
    fi

    print_step "Checking for processes on port $BACKEND_PORT (backend)..."
    BACKEND_PID=$(lsof -ti:$BACKEND_PORT 2>/dev/null || true)
    if [ -n "$BACKEND_PID" ]; then
        print_info "Found process(es) on port $BACKEND_PORT: $BACKEND_PID"
        echo "$BACKEND_PID" | xargs -r kill -9 2>/dev/null || true
        sleep 1
        print_success "Killed processes on port $BACKEND_PORT"
    else
        print_success "Port $BACKEND_PORT is clear"
    fi
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 2: CLOUD RUN BACKEND VERIFICATION
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
verify_cloud_run() {
    print_header "STAGE 2: CLOUD RUN BACKEND VERIFICATION"

    print_step "Checking Cloud Run backend health..."

    # Check health endpoint
    HEALTH_RESPONSE=$(curl -s --connect-timeout 10 "${CLOUD_RUN_URL}/health" 2>/dev/null || echo "FAILED")

    if echo "$HEALTH_RESPONSE" | grep -q "healthy"; then
        print_success "Cloud Run backend is healthy"

        # Extract version info if available
        if command -v jq &> /dev/null; then
            VERSION=$(echo "$HEALTH_RESPONSE" | jq -r '.version // "unknown"' 2>/dev/null || echo "unknown")
            REDIS_STATUS=$(echo "$HEALTH_RESPONSE" | jq -r '.redis_status // "unknown"' 2>/dev/null || echo "unknown")
            print_info "Backend version: $VERSION"
            print_info "Redis status: $REDIS_STATUS"
        fi

        # Get current deployment info
        print_step "Fetching Cloud Run deployment info..."
        DEPLOYED_REVISION=$(gcloud run services describe maze-solver-backend \
            --region=us-central1 \
            --format='value(status.latestReadyRevisionName)' 2>/dev/null || echo "unknown")
        print_info "Active revision: $DEPLOYED_REVISION"

        return 0
    else
        print_error "Cloud Run backend health check failed"
        print_info "Response: $HEALTH_RESPONSE"
        print_info "URL: ${CLOUD_RUN_URL}/health"
        return 1
    fi
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 3: GCE GPU RENDERER VERIFICATION
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
verify_gce_gpu() {
    print_header "STAGE 3: GCE GPU RENDERER VERIFICATION"

    print_step "Checking GCE GPU renderer health..."

    # Check health endpoint
    HEALTH_RESPONSE=$(curl -s --connect-timeout 15 "${GCE_GPU_URL}/health" 2>/dev/null || echo "FAILED")

    if echo "$HEALTH_RESPONSE" | grep -q "healthy\|ok\|running"; then
        print_success "GCE GPU renderer is healthy"

        # Extract version info if available
        if command -v jq &> /dev/null && [ "$HEALTH_RESPONSE" != "FAILED" ]; then
            GPU_STATUS=$(echo "$HEALTH_RESPONSE" | jq -r '.gpu_status // "unknown"' 2>/dev/null || echo "unknown")
            print_info "GPU status: $GPU_STATUS"
        fi

        # Check VM status
        print_step "Checking GCE VM status..."
        VM_STATUS=$(gcloud compute instances describe $GCE_VM_NAME \
            --zone=$GCE_VM_ZONE \
            --format='value(status)' 2>/dev/null || echo "unknown")
        print_info "VM status: $VM_STATUS"

        return 0
    else
        print_error "GCE GPU renderer health check failed"
        print_info "Response: $HEALTH_RESPONSE"
        print_info "URL: ${GCE_GPU_URL}/health"

        # Check if VM is running
        print_step "Checking if VM is running..."
        VM_STATUS=$(gcloud compute instances describe $GCE_VM_NAME \
            --zone=$GCE_VM_ZONE \
            --format='value(status)' 2>/dev/null || echo "NOT_FOUND")

        if [ "$VM_STATUS" = "RUNNING" ]; then
            print_info "VM is running but health check failed - service may not be started"
            print_info "Try: gcloud compute ssh $GCE_VM_NAME --zone=$GCE_VM_ZONE -- 'sudo systemctl status gpu-renderer'"
        elif [ "$VM_STATUS" = "TERMINATED" ] || [ "$VM_STATUS" = "STOPPED" ]; then
            print_info "VM is stopped. Start with:"
            print_info "gcloud compute instances start $GCE_VM_NAME --zone=$GCE_VM_ZONE"
        else
            print_info "VM status: $VM_STATUS"
        fi

        return 1
    fi
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 4: LOCAL SERVER STARTUP
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
start_local_servers() {
    if [ "$SKIP_LOCAL" = true ]; then
        print_header "STAGE 4: LOCAL SERVERS (SKIPPED)"
        print_info "Using deployed services instead of local servers"
        return 0
    fi

    print_header "STAGE 4: LOCAL SERVER STARTUP"

    # Check if frontend is already running
    if curl -s -k --connect-timeout 5 "$FRONTEND_URL" > /dev/null 2>&1; then
        print_success "Frontend already running at $FRONTEND_URL"
        return 0
    fi

    print_info "Playwright will auto-start the frontend server"
    print_info "Frontend URL: $FRONTEND_URL"
    return 0
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 5: READINESS CHECK
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
check_readiness() {
    print_header "STAGE 5: READINESS CHECK"

    local ALL_READY=true

    # Check Cloud Run
    print_step "Verifying Cloud Run backend..."
    if curl -s --connect-timeout 5 "${CLOUD_RUN_URL}/health" | grep -q "healthy"; then
        print_success "Cloud Run backend ready"
    else
        print_error "Cloud Run backend not ready"
        ALL_READY=false
    fi

    # Check GCE GPU
    print_step "Verifying GCE GPU renderer..."
    if curl -s --connect-timeout 10 "${GCE_GPU_URL}/health" 2>/dev/null | grep -q "healthy\|ok\|running"; then
        print_success "GCE GPU renderer ready"
    else
        print_error "GCE GPU renderer not ready"
        ALL_READY=false
    fi

    if [ "$ALL_READY" = true ]; then
        print_success "All services ready for E2E testing"
        return 0
    else
        print_error "Some services are not ready"
        return 1
    fi
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# STAGE 6: RUN E2E TESTS
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
run_e2e_tests() {
    if [ "$CHECK_ONLY" = true ]; then
        print_header "STAGE 6: E2E TESTS (SKIPPED)"
        print_info "Check-only mode - skipping tests"
        return 0
    fi

    print_header "STAGE 6: RUNNING E2E TESTS"

    print_step "Launching Playwright E2E tests..."
    echo ""

    # Run the E2E test script
    "$SCRIPT_DIR/test-e2e.sh" $HEADED
    return $?
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# MAIN EXECUTION
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

print_header "E2E PRE-FLIGHT CHECK & TEST RUNNER"
echo -e "${CYAN}Started: $(date)${NC}"
echo ""

# Track overall status
PREFLIGHT_PASSED=true

# Stage 1: Cleanup ports
cleanup_ports

# Stage 2: Verify Cloud Run
if ! verify_cloud_run; then
    PREFLIGHT_PASSED=false
    print_error "Cloud Run verification failed - tests may fail at BACKEND_TO_FRONTEND stage"
fi

# Stage 3: Verify GCE GPU
if ! verify_gce_gpu; then
    PREFLIGHT_PASSED=false
    print_error "GCE GPU verification failed - tests may fail at RUST_INTERPRETATION or SHADER_WGPU_VULKAN stage"
fi

# Stage 4: Start local servers
start_local_servers

# Stage 5: Readiness check
if ! check_readiness; then
    PREFLIGHT_PASSED=false
fi

# Summary before tests
print_header "PRE-FLIGHT SUMMARY"
if [ "$PREFLIGHT_PASSED" = true ]; then
    print_success "All pre-flight checks passed"
else
    print_error "Some pre-flight checks failed"
    print_info "Tests will run but may fail due to service issues"
fi
echo ""

# Stage 6: Run E2E tests
TEST_EXIT_CODE=0
run_e2e_tests || TEST_EXIT_CODE=$?

# Final status
print_header "FINAL STATUS"
echo -e "${CYAN}Completed: $(date)${NC}"
echo ""

if [ $TEST_EXIT_CODE -eq 0 ] && [ "$PREFLIGHT_PASSED" = true ]; then
    print_success "ALL CHECKS AND TESTS PASSED"
    exit 0
else
    print_error "PREFLIGHT OR TESTS FAILED"
    if [ "$PREFLIGHT_PASSED" = false ]; then
        print_info "Pre-flight issues detected - check service health"
    fi
    if [ $TEST_EXIT_CODE -ne 0 ]; then
        print_info "E2E tests failed - check /tmp/e2e-maze-results.json"
    fi
    exit 1
fi
