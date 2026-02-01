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
  // RALPH[dxq:1] Disabled GPU renderer - infrastructure is down (Cloud Run service deleted, GCE VM terminated)
  useGpuRenderer: false,   // Set to true to use GPU renderer instead of backend

  // Network logging for debugging (development only)
  enableNetworkLogging: true  // Logs all API communications to console and localStorage
};
