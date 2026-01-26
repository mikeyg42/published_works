"""
Application configuration
"""
import os


class Settings:
    """Application settings and configuration"""

    # Environment
    ENVIRONMENT: str = os.environ.get("ENVIRONMENT", "production").lower()

    # API Configuration
    API_TITLE: str = "Maze Solver API"
    API_DESCRIPTION: str = "Professional maze solving and visualization API"
    API_VERSION: str = "2.0.0"

    # External Services
    # GPU Proxy Cloud Function URL - starts VM on demand
    # This proxy handles starting the GPU VM if it's stopped
    # Format: https://REGION-PROJECT_ID.cloudfunctions.net/FUNCTION_NAME
    GPU_PROXY_URL: str = os.environ.get(
        "GPU_PROXY_URL",
        "https://us-central1-resume-page-430800.cloudfunctions.net/gpu-renderer-proxy"
    )

    # Direct GPU Renderer URL (Compute Engine VM) - used by proxy internally
    # This is the actual GPU VM, not called directly by frontend/backend
    # Note: VM zone/name configured in gpu_proxy_function via env vars (ZONE, INSTANCE_NAME)
    GPU_RENDERER_URL: str = os.environ.get(
        "GPU_RENDERER_URL",
        "http://gpu-renderer-vm:8080"  # Internal, managed by proxy
    )

    # CORS Configuration
    @property
    def CORS_ORIGINS(self) -> list:
        if self.ENVIRONMENT == "development":
            return [
                "https://localhost:4200",    # Angular default
                "https://localhost:3000",    # React/Next.js default
                "https://localhost:8000",    # FastAPI/Django default
                "https://localhost:8080",    # General development
                "https://127.0.0.1:4200",
                "https://127.0.0.1:3000",
                "https://127.0.0.1:8000",
                "https://127.0.0.1:8080",
            ]
        return [
                "https://michaelglendinning.com",
                "https://www.michaelglendinning.com",
            ]

    @property
    def TRUSTED_HOSTS(self) -> list:
        hosts = ["michaelglendinning.com", "*"]
        if self.ENVIRONMENT == "development":
            hosts.extend(["localhost", "127.0.0.1"])
        return list(set(hosts))

    # Headers
    CORS_ALLOW_HEADERS = [
        "Accept",
        "Accept-Language",
        "Content-Language",
        "Content-Type",
        "Authorization",
        "X-Requested-With",
        "X-Device-Fingerprint",
        "X-Request-ID",
    ]

    CORS_EXPOSE_HEADERS = [
        "X-Process-Time",
        "X-Request-ID",
        "X-RateLimit-Limit",
        "X-RateLimit-Remaining",
        "Retry-After"
    ]

# Global settings instance
settings = Settings()