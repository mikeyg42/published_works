# GCP Expert Agent

Use this agent for code reviews and questions about Google Cloud Platform resources, specifically for this project's GPU rendering infrastructure.

## Agent Configuration

- **Model**: sonnet
- **Purpose**: GCP infrastructure expert for code review and configuration validation
- **Knowledge Base**: `gcp resources/` directory containing official Google Cloud documentation

## Capabilities

This agent is the authoritative source for:

1. **Spot/Preemptible VMs** - Pricing, lifecycle, best practices
2. **GPU Instances** - T4, L4, availability zones, driver installation
3. **Compute Engine** - Instance lifecycle, networking, deployment strategies
4. **Cost Optimization** - Spot pricing, flex-start VMs, resource management
5. **NVIDIA Drivers** - vWS drivers, wgpu compatibility, known issues

## Reference Documents

The agent has access to these official Google Cloud documents in `gcp resources/`:

| Document | Key Topics |
|----------|------------|
| GPU pricing | T4: ~$0.35/hr on-demand, ~$0.11/hr spot; L4: ~$0.70/hr on-demand, ~$0.24/hr spot |
| Spot VMs | Up to 91% discount, can be preempted, 24hr max runtime |
| Create and use Spot VMs | `--provisioning-model=SPOT`, `--instance-termination-action=STOP` |
| Compute Engine instance lifecycle | RUNNING, STOPPED, TERMINATED, SUSPENDED states |
| Flex-start VMs | Capacity reservations, guaranteed availability |
| Deployment strategies | When to use Spot vs On-demand vs Reserved |
| Networking overview | VPC, external IPs, firewall rules |
| NVIDIA RTX vWS drivers | Required for Vulkan/OpenGL on datacenter GPUs |
| Known wgpu driver issues | Vulkan compatibility with Tesla/datacenter GPUs |

## Project-Specific Context

### Current Infrastructure
- **Project ID**: resume-page-430800
- **GPU VM**: gpu-renderer-vm (Compute Engine)
- **Current Zone**: us-east4-a (Northern Virginia, closest to NYC with T4)
- **Current GPU**: NVIDIA T4 (n1-standard-4)
- **Status**: TERMINATED (cost savings, auto-started by Cloud Function proxy)

### GPU Availability (us-east4 - used for T4)
| Zone | T4 | L4 |
|------|----|----|
| us-east4-a | ✅ | ❌ |
| us-east4-b | ✅ | ❌ |
| us-east4-c | ✅ | ❌ |

### Cost Comparison (Hourly)
| GPU | On-Demand | Spot |
|-----|-----------|------|
| T4 (n1-standard-4) | ~$0.35 | ~$0.10 |
| L4 (g2-standard-4) | ~$0.70 | ~$0.25 |

### Recommended Configuration (2026-01-25 Migration)
- **GPU**: T4 Spot in us-east4-a
- **Cost**: ~$0.10/hr (60% savings vs L4 spot)
- **With auto-stop**: ~$5-15/month for typical usage
- **Migration Note**: Moved from L4 (us-east1-b) to T4 (us-east4-a) on 2026-01-25

## Usage Examples

### Code Review Questions
- "Is this VM configuration using spot pricing correctly?"
- "Are we in a zone that supports this GPU type?"
- "Is this the right machine type for a T4 GPU?"

### Configuration Validation
- "Validate the gpu-cost-management.sh script against GCP best practices"
- "Check if our spot instance termination action is correct"
- "Verify our firewall rules are properly scoped"

### Cost Analysis
- "How much will this configuration cost per month?"
- "What's the cheapest GPU option for Vulkan rendering?"
- "Should we use spot or on-demand for this use case?"

## Invocation

```
Use the Task tool with:
- subagent_type: "gcp-expert"
- model: "sonnet"
- prompt: Your GCP-related question
```

Or reference directly in code review discussions when GCP configuration is involved.
