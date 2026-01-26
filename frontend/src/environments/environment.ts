export const environment = {
  production: false,
  websocketUrl: '',  // Not used - Cloud Run backend only supports REST
  visualizeUrl: (sessionId: string) => ``,  // Not used - Cloud Run backend only supports REST

  // RALPH[myj:5] Changed to relative paths to use Angular dev server proxy (proxy.conf.json)
  // This avoids CORS issues since Cloud Run runs with ENVIRONMENT=production (only allows michaelglendinning.com)
  // The proxy forwards requests to Cloud Run URLs with proper origin headers
  // Production uses same-origin requests (no proxy needed)
  restUrl: `/api/rest/maze-solver`,

  // GPU Renderer: Use proxy path that routes to GPU renderer
  // proxy.conf.json maps /gpu-api -> http://34.23.155.183:8080
  gpuRendererUrl: '/gpu-api',

  preferWebsocket: false,  // Cloud Run backend only supports REST API
  // GPU rendering is the CORE FEATURE - NEVER set this to false
  // If GPU VM is down, start it: cd gpu_renderer && ./gpu-cost-management.sh start
  useGpuRenderer: true,   // MUST be true - GPU path tracing is the product

  // Network logging for debugging (development only)
  enableNetworkLogging: true  // Logs all API communications to console and localStorage
};
