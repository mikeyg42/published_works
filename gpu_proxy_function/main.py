"""
GPU Renderer Proxy Cloud Function

This Cloud Function acts as a proxy to the GPU renderer VM, starting it on-demand
if it's stopped. This enables a "pay only when used" model for GPU rendering.

Architecture:
1. Frontend/Backend calls this proxy instead of GPU VM directly
2. Proxy checks if VM is running
3. If stopped, starts VM and waits for it to be healthy
4. Forwards request to GPU VM
5. Returns response

Endpoints:
- POST /render - Proxy render request (starts VM if needed)
- POST /warmup - Just start the VM (call early to reduce latency)
- POST /auto-stop - Called by Cloud Scheduler to stop idle VMs
- GET /status - Check VM and proxy status
- GET /health - Health check for the proxy itself

CHANGE LOG:
2026-01-18: Created for cost optimization
            - Enables T4 spot instances (~$0.10/hr)
            - VM auto-stops after idle, this proxy restarts it
2026-01-19: P1 FIX - Restricted CORS to michaelglendinning.com (was '*')
            P2 FIX - Added handling for SUSPENDING/SUSPENDED/REPAIRING states
            Added /auto-stop endpoint for Cloud Scheduler integration
2026-01-19: CRITICAL FIX - Auto-stop now uses CPU utilization, not uptime
            - Queries Cloud Monitoring API for avg CPU over last 5 minutes
            - Only stops VM if CPU < 5% (configurable via CPU_IDLE_THRESHOLD)
            - Prevents killing active render jobs
"""

import functions_framework
from flask import jsonify, request, Response
from google.cloud import compute_v1
from google.cloud import monitoring_v3
from google.protobuf import duration_pb2
import requests
import time
import os
import logging
from datetime import datetime, timezone, timedelta

# Configuration
# 2026-01-25: Migrated from us-east1-b (L4) to us-east4-a (T4) for 60% cost savings
PROJECT_ID = os.environ.get('PROJECT_ID', 'resume-page-430800')
ZONE = os.environ.get('ZONE', 'us-east4-a')
INSTANCE_NAME = os.environ.get('INSTANCE_NAME', 'gpu-renderer-vm')
GPU_RENDERER_PORT = 8080
STARTUP_TIMEOUT = 180  # Max seconds to wait for VM startup
HEALTH_CHECK_INTERVAL = 5  # Seconds between health checks
IDLE_TIMEOUT_MINUTES = int(os.environ.get('IDLE_TIMEOUT_MINUTES', '10'))  # Auto-stop after this many minutes
CPU_IDLE_THRESHOLD = float(os.environ.get('CPU_IDLE_THRESHOLD', '0.05'))  # 5% CPU = idle
MIN_UPTIME_BEFORE_STOP = int(os.environ.get('MIN_UPTIME_BEFORE_STOP', '5'))  # Don't stop VMs running < 5 min

# CORS Configuration - matches backend/config.py
# Note: localhost:4200 included for development - remove in strict production
ALLOWED_ORIGINS = [
    'https://michaelglendinning.com',
    'https://localhost:4200',
    'http://localhost:4200'
]

# Initialize clients
compute_client = compute_v1.InstancesClient()
monitoring_client = monitoring_v3.MetricServiceClient()

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)


def get_instance_status():
    """Get the current status of the GPU VM."""
    try:
        instance = compute_client.get(
            project=PROJECT_ID,
            zone=ZONE,
            instance=INSTANCE_NAME
        )

        # Get external IP if running
        external_ip = None
        if instance.network_interfaces:
            for interface in instance.network_interfaces:
                if interface.access_configs:
                    for config in interface.access_configs:
                        if config.nat_i_p:
                            external_ip = config.nat_i_p
                            break

        return {
            'status': instance.status,
            'external_ip': external_ip,
            'machine_type': instance.machine_type.split('/')[-1] if instance.machine_type else None
        }
    except Exception as e:
        logger.error(f"Error getting instance status: {e}")
        return {'status': 'ERROR', 'error': str(e)}


def start_instance():
    """Start the GPU VM if it's stopped."""
    try:
        status = get_instance_status()

        if status['status'] == 'RUNNING':
            logger.info("VM is already running")
            return True

        if status['status'] in ['TERMINATED', 'STOPPED']:
            logger.info(f"Starting VM (current status: {status['status']})")
            operation = compute_client.start(
                project=PROJECT_ID,
                zone=ZONE,
                instance=INSTANCE_NAME
            )
            # Wait for operation to complete
            logger.info("Waiting for start operation...")
            return True

        if status['status'] in ['STAGING', 'PROVISIONING']:
            logger.info(f"VM is starting (status: {status['status']})")
            return True

        # Handle transitional and suspended states
        if status['status'] == 'SUSPENDING':
            logger.info("VM is suspending, waiting for it to complete before starting")
            # Can't start while suspending, but wait_for_healthy will handle the delay
            return True

        if status['status'] == 'SUSPENDED':
            logger.info("Resuming suspended VM")
            operation = compute_client.resume(
                project=PROJECT_ID,
                zone=ZONE,
                instance=INSTANCE_NAME
            )
            logger.info("Resume operation initiated...")
            return True

        if status['status'] == 'REPAIRING':
            logger.info("VM is being repaired by GCP, waiting for completion")
            # Can't do anything while repairing, wait_for_healthy will handle this
            return True

        if status['status'] == 'STOPPING':
            logger.info("VM is stopping, will start after it completes")
            # wait_for_healthy will handle waiting for STOPPED then we can start
            return True

        logger.warning(f"VM in unexpected state: {status['status']}")
        return False

    except Exception as e:
        logger.error(f"Error starting instance: {e}")
        return False


def stop_instance():
    """Stop the GPU VM."""
    try:
        status = get_instance_status()

        if status['status'] != 'RUNNING':
            logger.info(f"VM is not running (status: {status['status']}), nothing to stop")
            return True

        logger.info("Stopping VM...")
        compute_client.stop(
            project=PROJECT_ID,
            zone=ZONE,
            instance=INSTANCE_NAME
        )
        logger.info("Stop operation initiated")
        return True

    except Exception as e:
        logger.error(f"Error stopping instance: {e}")
        return False


def get_vm_uptime_minutes():
    """Get how long the VM has been running in minutes."""
    try:
        instance = compute_client.get(
            project=PROJECT_ID,
            zone=ZONE,
            instance=INSTANCE_NAME
        )

        if instance.status != 'RUNNING':
            return 0

        # lastStartTimestamp is when the VM last started
        if instance.last_start_timestamp:
            start_time = datetime.fromisoformat(instance.last_start_timestamp.replace('Z', '+00:00'))
            now = datetime.now(timezone.utc)
            uptime = (now - start_time).total_seconds() / 60
            return uptime

        return 0

    except Exception as e:
        logger.error(f"Error getting VM uptime: {e}")
        return 0


def get_cpu_utilization(minutes=5):
    """
    Get average CPU utilization over the last N minutes using Cloud Monitoring.
    Returns tuple of (avg_cpu_percent, data_available).
    CPU is returned as a fraction (0.05 = 5%).
    """
    try:
        # Get the instance ID (needed for the metric filter)
        instance = compute_client.get(
            project=PROJECT_ID,
            zone=ZONE,
            instance=INSTANCE_NAME
        )
        instance_id = str(instance.id)

        # Query Cloud Monitoring for CPU utilization
        now = datetime.now(timezone.utc)
        interval = monitoring_v3.TimeInterval({
            'end_time': {'seconds': int(now.timestamp())},
            'start_time': {'seconds': int((now - timedelta(minutes=minutes)).timestamp())}
        })

        # Build the filter for this specific instance
        filter_str = (
            f'metric.type="compute.googleapis.com/instance/cpu/utilization" '
            f'AND resource.labels.instance_id="{instance_id}"'
        )

        results = monitoring_client.list_time_series(
            request={
                'name': f'projects/{PROJECT_ID}',
                'filter': filter_str,
                'interval': interval,
                'view': monitoring_v3.ListTimeSeriesRequest.TimeSeriesView.FULL
            }
        )

        # Calculate average CPU across all data points
        cpu_values = []
        for series in results:
            for point in series.points:
                cpu_values.append(point.value.double_value)

        if cpu_values:
            avg_cpu = sum(cpu_values) / len(cpu_values)
            logger.info(f"CPU utilization: {avg_cpu*100:.1f}% (from {len(cpu_values)} samples)")
            return avg_cpu, True
        else:
            logger.warning("No CPU metrics available (VM may have just started)")
            return 0, False

    except Exception as e:
        logger.error(f"Error getting CPU utilization: {e}")
        return 0, False


def is_vm_idle():
    """
    Determine if the VM is idle based on CPU utilization.
    Returns tuple of (is_idle, reason_string).
    """
    uptime = get_vm_uptime_minutes()

    # Don't stop VMs that just started (metrics not available yet)
    if uptime < MIN_UPTIME_BEFORE_STOP:
        return False, f"VM uptime ({uptime:.1f}min) below minimum ({MIN_UPTIME_BEFORE_STOP}min)"

    # Get CPU utilization
    avg_cpu, data_available = get_cpu_utilization(minutes=5)

    if not data_available:
        # No metrics yet - be conservative, don't stop
        return False, "CPU metrics not available yet"

    # Check if CPU is below idle threshold
    if avg_cpu < CPU_IDLE_THRESHOLD:
        return True, f"CPU idle ({avg_cpu*100:.1f}% < {CPU_IDLE_THRESHOLD*100:.0f}% threshold)"
    else:
        return False, f"CPU active ({avg_cpu*100:.1f}% >= {CPU_IDLE_THRESHOLD*100:.0f}% threshold)"


def wait_for_healthy(timeout=STARTUP_TIMEOUT):
    """Wait for the GPU renderer to become healthy."""
    start_time = time.time()

    while time.time() - start_time < timeout:
        status = get_instance_status()

        if status['status'] != 'RUNNING':
            logger.info(f"Waiting for VM to start (status: {status['status']})")

            # If VM finished stopping/suspending, try to start it
            if status['status'] in ['STOPPED', 'TERMINATED', 'SUSPENDED']:
                start_instance()

            time.sleep(HEALTH_CHECK_INTERVAL)
            continue

        external_ip = status.get('external_ip')
        if not external_ip:
            logger.info("Waiting for external IP...")
            time.sleep(HEALTH_CHECK_INTERVAL)
            continue

        # Try health check
        try:
            health_url = f"http://{external_ip}:{GPU_RENDERER_PORT}/health"
            response = requests.get(health_url, timeout=5)
            if response.status_code == 200:
                logger.info(f"GPU renderer is healthy at {external_ip}")
                return external_ip
        except requests.exceptions.RequestException as e:
            logger.info(f"Health check failed (VM still starting): {e}")

        time.sleep(HEALTH_CHECK_INTERVAL)

    logger.error(f"Timeout waiting for GPU renderer after {timeout}s")
    return None


def proxy_request(external_ip, path, method='GET', data=None, headers=None):
    """Proxy a request to the GPU renderer."""
    url = f"http://{external_ip}:{GPU_RENDERER_PORT}{path}"

    # Filter headers
    proxy_headers = {}
    if headers:
        for key, value in headers.items():
            if key.lower() not in ['host', 'content-length', 'transfer-encoding']:
                proxy_headers[key] = value

    try:
        if method == 'GET':
            response = requests.get(url, headers=proxy_headers, timeout=300)
        elif method == 'POST':
            response = requests.post(url, json=data, headers=proxy_headers, timeout=300)
        else:
            response = requests.request(method, url, json=data, headers=proxy_headers, timeout=300)

        # Return the response
        return Response(
            response.content,
            status=response.status_code,
            headers=dict(response.headers)
        )
    except Exception as e:
        logger.error(f"Proxy request failed: {e}")
        return jsonify({'error': str(e)}), 502


def get_cors_origin(request):
    """Get the appropriate CORS origin header based on request origin."""
    origin = request.headers.get('Origin', '')
    if origin in ALLOWED_ORIGINS:
        return origin
    # Default to production origin
    return ALLOWED_ORIGINS[0] if ALLOWED_ORIGINS else ''


@functions_framework.http
def gpu_proxy(request):
    """Main entry point for the Cloud Function."""

    # Determine allowed origin for this request
    allowed_origin = get_cors_origin(request)

    # Handle CORS preflight
    if request.method == 'OPTIONS':
        headers = {
            'Access-Control-Allow-Origin': allowed_origin,
            'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
            'Access-Control-Allow-Headers': 'Content-Type, X-Device-Fingerprint, X-Request-ID',
            'Access-Control-Max-Age': '3600'
        }
        return ('', 204, headers)

    # CORS headers for all responses
    cors_headers = {
        'Access-Control-Allow-Origin': allowed_origin
    }

    path = request.path

    # Health check for the proxy itself
    if path == '/health' or path == '/':
        return (jsonify({
            'status': 'healthy',
            'service': 'gpu-proxy',
            'vm_status': get_instance_status()
        }), 200, cors_headers)

    # Status endpoint
    if path == '/status':
        status = get_instance_status()
        return (jsonify(status), 200, cors_headers)

    # Warmup endpoint - just start the VM, don't wait for full health
    if path == '/warmup':
        started = start_instance()
        status = get_instance_status()
        return (jsonify({
            'started': started,
            'vm_status': status['status'],
            'message': 'VM start initiated' if started else 'Failed to start VM'
        }), 200 if started else 500, cors_headers)

    # Auto-stop endpoint - called by Cloud Scheduler to stop idle VMs
    # Uses CPU utilization as a proxy for activity (not just uptime)
    if path == '/auto-stop':
        status = get_instance_status()

        if status['status'] != 'RUNNING':
            return (jsonify({
                'action': 'none',
                'reason': f"VM not running (status: {status['status']})",
                'vm_status': status['status']
            }), 200, cors_headers)

        uptime_minutes = get_vm_uptime_minutes()
        is_idle, idle_reason = is_vm_idle()

        logger.info(f"Auto-stop check: uptime={uptime_minutes:.1f}min, is_idle={is_idle}, reason={idle_reason}")

        if is_idle:
            # VM is idle based on CPU usage - stop it
            stopped = stop_instance()
            return (jsonify({
                'action': 'stopped',
                'reason': idle_reason,
                'uptime_minutes': round(uptime_minutes, 1),
                'cpu_threshold': f"{CPU_IDLE_THRESHOLD*100:.0f}%",
                'stopped': stopped
            }), 200, cors_headers)
        else:
            return (jsonify({
                'action': 'none',
                'reason': idle_reason,
                'uptime_minutes': round(uptime_minutes, 1),
                'vm_status': status['status']
            }), 200, cors_headers)

    # All other requests: ensure VM is running and proxy
    logger.info(f"Proxying request: {request.method} {path}")

    # Start VM if needed
    start_instance()

    # Wait for VM to be healthy
    external_ip = wait_for_healthy()

    if not external_ip:
        return (jsonify({
            'error': 'GPU VM failed to start or become healthy',
            'vm_status': get_instance_status()
        }), 503, cors_headers)

    # Proxy the request
    data = request.get_json(silent=True)
    response = proxy_request(
        external_ip,
        path,
        method=request.method,
        data=data,
        headers=dict(request.headers)
    )

    # Add CORS headers to response
    if isinstance(response, tuple):
        body, status, headers = response if len(response) == 3 else (*response, {})
        headers.update(cors_headers)
        return (body, status, headers)
    else:
        response.headers.update(cors_headers)
        return response
