    export const environment = {
      production: true,
      websocketUrl: '',  // Not used - Cloud Run backend only supports REST
      visualizeUrl: (sessionId: string) => ``,  // Not used - Cloud Run backend only supports REST
      restUrl: `https://maze-solver-backend-349144859836.us-central1.run.app/api/rest/maze-solver`,

      // GPU Renderer via Cloud Function Proxy (starts VM on demand)
      // 2026-01-18: Changed to Cloud Function proxy for cost optimization
      // The proxy starts the Compute Engine GPU VM if it's stopped
      // Cost: ~$0.10/hr (T4 spot) instead of ~$0.70/hr (L4 always-on)
      gpuRendererUrl: 'https://us-central1-resume-page-430800.cloudfunctions.net/gpu-renderer-proxy',

      preferWebsocket: false,  // Cloud Run backend only supports REST API
      // Set to true after deploying Cloud Function and T4 spot instance
      // Run: cd gpu_proxy_function && ./deploy.sh
      // Run: cd gpu_renderer && ./gpu-cost-management.sh create-t4
      useGpuRenderer: true,

      // Network logging disabled in production
      enableNetworkLogging: false
    };