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
- **Current Zone**: us-east1-b
- **Current GPU**: NVIDIA L4 (g2-standard-4)
- **Status**: TERMINATED (cost savings)

### GPU Availability in us-east1
| Zone | T4 | L4 |
|------|----|----|
| us-east1-b | ❌ | ✅ |
| us-east1-c | ✅ | ✅ |
| us-east1-d | ✅ | ✅ |

### Cost Comparison (Hourly)
| GPU | On-Demand | Spot |
|-----|-----------|------|
| T4 (n1-standard-4) | ~$0.35 | ~$0.11 |
| L4 (g2-standard-4) | ~$0.70 | ~$0.24 |

### Recommended Configuration
- **GPU**: L4 Spot in us-east1-b (no zone change needed)
- **Cost**: ~$0.24/hr (vs $0.70/hr on-demand = 66% savings)
- **With auto-stop**: ~$15-30/month for typical usage

## Usage Examples

### Code Review Questions
- "Is this VM configuration using spot pricing correctly?"
- "Are we in a zone that supports this GPU type?"
- "Is this the right machine type for an L4 GPU?"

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
