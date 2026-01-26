# GCP Resources Index

**Last Updated**: 2026-01-25 (Migrated from L4 us-east1-b to T4 us-east4-a)
**Purpose**: Quick reference index for GCP documentation relevant to this project

## Quick Reference

### GPU Pricing (us-east4 region - current)

| GPU | Machine Type | On-Demand $/hr | Spot $/hr | Spot Savings |
|-----|--------------|----------------|-----------|--------------|
| NVIDIA T4 | n1-standard-4 | ~$0.35 | ~$0.10 | 71% |
| NVIDIA L4 | g2-standard-4 | ~$0.70 | ~$0.25 | 64% |

*Source: GPU pricing _ Google Cloud.pdf*

### GPU Zone Availability (us-east4 - current region)

| Zone | T4 | L4 | Notes |
|------|----|----|-------|
| us-east4-a | ✅ | ❌ | **Current VM location (2026-01-25)** |
| us-east4-b | ✅ | ❌ | T4 available |
| us-east4-c | ✅ | ❌ | T4 available |

### Spot VM Key Facts

- **Max discount**: Up to 91% off on-demand pricing
- **Preemption**: Google can reclaim at any time with 30-second warning
- **Max runtime**: 24 hours (then automatically preempted)
- **Termination action**: Can be STOP (recommended) or DELETE
- **Use case**: Fault-tolerant, batch, stateless workloads

*Source: Spot VMs _ Compute Engine _ Google Cloud Documentation.pdf*

### Creating Spot VMs

```bash
# T4 Spot in us-east4-a (current configuration as of 2026-01-25)
gcloud compute instances create INSTANCE_NAME \
    --provisioning-model=SPOT \
    --instance-termination-action=STOP \
    --machine-type=n1-standard-4 \
    --accelerator=type=nvidia-tesla-t4,count=1 \
    --zone=us-east4-a
```

Key flags:
- `--provisioning-model=SPOT` - Makes it a spot instance
- `--instance-termination-action=STOP` - Stop (not delete) on preemption
- `--maintenance-policy=TERMINATE` - Required for GPU instances

*Source: Create and use Spot VMs _ Compute Engine _ Google Cloud Documentation.pdf*

### Instance Lifecycle States

| State | Billing | Can Restart | Description |
|-------|---------|-------------|-------------|
| RUNNING | ✅ Yes | N/A | Instance is running |
| STOPPED | ❌ No (except disk) | ✅ Yes | Gracefully stopped |
| TERMINATED | ❌ No (except disk) | ✅ Yes | Preempted or failed |
| SUSPENDED | Reduced | ✅ Yes | Memory preserved |

*Source: Compute Engine instance lifecycle _ Google Cloud Documentation.pdf*

### NVIDIA Driver Requirements for Vulkan

For Vulkan/WebGPU rendering on datacenter GPUs (T4, L4):

1. **Standard CUDA drivers**: Only support compute, NOT graphics
2. **vWS (Virtual Workstation) drivers**: Required for Vulkan/OpenGL
3. **Installation**: Use `install-nvidia-driver=true` metadata or manual install

```bash
# For Container-Optimized OS with vWS drivers
--metadata="install-nvidia-driver=true"

# Verify Vulkan support
vulkaninfo --summary
```

*Source: Install drivers for NVIDIA RTX Virtual Workstations (vWS) _ Compute Engine _ Google Cloud Documentation.pdf*

### Known wgpu/Vulkan Issues

Common issues with wgpu on datacenter GPUs:

1. **Missing Vulkan extensions**: Some Tesla GPUs lack graphics extensions
2. **Driver version mismatches**: Ensure driver matches GPU architecture
3. **Headless rendering**: May require virtual display or EGL setup
4. **Memory allocation**: Large allocations may fail on shared GPU memory

*Source: Known Driver Issues · gfx-rs_wgpu Wiki · GitHub.pdf*

### Deployment Strategy Decision Tree

```
Is your workload fault-tolerant?
├── YES: Can it handle preemption?
│   ├── YES → Use Spot VMs (cheapest)
│   └── NO → Use On-demand or Reserved
└── NO: Is it latency-sensitive?
    ├── YES → Use On-demand with SSD
    └── NO → Consider Flex-start VMs
```

*Source: Choose a Compute Engine deployment strategy for your workload _ Google Cloud Documentation.pdf*

---

## Document Summaries

### 1. GPU pricing _ Google Cloud.pdf
- Complete pricing tables for all NVIDIA GPUs on GCP
- Regional pricing variations
- Committed use discounts

### 2. Spot VMs _ Compute Engine _ Google Cloud Documentation.pdf
- What Spot VMs are and how they work
- Preemption behavior and handling
- Best practices for spot workloads

### 3. Create and use Spot VMs _ Compute Engine _ Google Cloud Documentation.pdf
- Step-by-step creation guide
- CLI and Console instructions
- Termination action configuration

### 4. Compute Engine instance lifecycle _ Google Cloud Documentation.pdf
- All instance states explained
- Transitions between states
- Billing implications

### 5. About Flex-start VMs _ Compute Engine _ Google Cloud Documentation.pdf
- Guaranteed capacity with flexibility
- Use cases and limitations
- Comparison with other options

### 6. Choose a Compute Engine deployment strategy _ Google Cloud Documentation.pdf
- Decision framework for VM types
- Cost vs reliability tradeoffs
- Workload-specific recommendations

### 7. Networking overview for VMs _ Google Cloud Documentation.pdf
- VPC configuration
- External IP assignment
- Firewall rules

### 8. Drivers for NVIDIA RTX Virtual Workstation (vWS) _ Compute Engine _ Google Cloud Documentation.pdf
- Driver download and installation
- Supported GPU/OS combinations
- Licensing requirements

### 9. Install drivers for NVIDIA RTX Virtual Workstations (vWS) _ Compute Engine _ Google Cloud Documentation.pdf
- Detailed installation steps
- Verification commands
- Troubleshooting

### 10. Known Driver Issues · gfx-rs_wgpu Wiki · GitHub.pdf
- wgpu-specific driver issues
- Workarounds for common problems
- GPU compatibility matrix

---

## Project-Specific Configuration

### Current Setup (2026-01-25 - Migrated to T4)
```yaml
Project: resume-page-430800
VM Name: gpu-renderer-vm
Zone: us-east4-a          # Changed from us-east1-b
Machine Type: n1-standard-4
GPU: nvidia-tesla-t4      # Changed from nvidia-l4
Status: TERMINATED        # Auto-started by Cloud Function proxy
Provisioning: SPOT
Termination Action: STOP
Auto-Stop: After 10 min idle (CPU < 5%)
Estimated Cost: ~$5-15/month (60% cheaper than L4)
```

### Previous Setup (before 2026-01-25)
```yaml
# DEPRECATED - migrated to T4 for cost savings
VM Name: gpu-renderer-vm
Zone: us-east1-b
Machine Type: g2-standard-4
GPU: nvidia-l4
```

### Key Scripts
- `gpu_renderer/gpu-cost-management.sh` - VM lifecycle management
- `gpu_renderer/deploy-compute-engine.sh` - Full deployment
- `gpu_proxy_function/deploy.sh` - Cloud Function proxy
