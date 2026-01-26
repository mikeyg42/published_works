# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

A full-stack maze solver application featuring a FastAPI backend with Rust optimization and an Angular frontend with Three.js/WebGPU visualization. The backend solves maze component pathfinding problems using OR-Tools constraint programming and generates visualizations. The frontend provides an interactive 3D hexagonal maze interface with advanced path tracing rendering.

**Recent Update (Dec 2025)**: Redis infrastructure refactored from cache pattern to distributed work pool with RediSearch indexing, improving query performance from O(n) to O(log n). See `REDIS_REFACTORING_SUMMARY.md` for details.

## Architecture

### Backend (Python + Rust)
- **FastAPI Server** (`backend/main.py`): Handles WebSocket and REST endpoints for maze solving
- **MazeSolver** (`backend/solver/maze_solver.py`): Core solver using OR-Tools CP-SAT and optional Rust acceleration
- **Rust Extension** (`backend/rust/`): PyO3-based native extension for performance-critical pathfinding
- **Redis Pool** (`redis_cache/maze_cache.py`): RediSearch-based distributed work pool with O(log n) queries (v4.0.0)
- **Redis Manager** (`redis_cache/manager.py`): Manages Redis services, rate limiting, and cache lifecycle
- **GraphVisualizer** (`backend/visualizer/graph_visualizer.py`): Generates component visualization images
- **GCS Integration** (`backend/utils/gcs_utils.py`): Google Cloud Storage uploads for production visualizations

### Frontend (Angular + Three.js)
- **HexMaze Component** (`frontend/src/app/hex-maze/`): Main 3D maze visualization
- **MazeSceneManager** (`services/maze-scene-manager.ts`): Three.js scene management and rendering
- **PathTracingWebGPUService** (`services/pathTracing_webgpu.service.ts`): WebGPU-based path tracing renderer
- **MazeSolverService** (`services/maze-solver.service.ts`): WebSocket client for backend communication
- **Animation Services**: Camera, lighting, and path animation controllers

### WebSocket Flow
1. Client connects to `/api/maze-solver` and sends maze data with `session_id`
2. Backend sends `processing_started` acknowledgment
3. Backend processes maze and sends `solution` with paths
4. Backend asynchronously generates visualization and uploads to GCS/local storage
5. Backend sends `visualization_ready` with image URL
6. Client can access visualization via `/api/visualize/{session_id}` endpoint

## Development Commands

### Backend

**Start development server:**
```bash
cd backend
ENVIRONMENT=development uvicorn backend.main:app --reload --host 0.0.0.0 --port 8000
```

**Build Rust extension:**
```bash
cd backend/rust
maturin develop --release
```

**Run with Redis (required for session caching):**
```bash
# Start Redis locally first
redis-server

# Set Redis URL if non-standard
export REDIS_URL=redis://localhost:6379/0
```

**Install Python dependencies:**
```bash
pip install -r requirements.txt
pip install -e .
```

### Frontend

**Start development server:**
```bash
cd frontend
npm run start  # Runs with SSL on https://localhost:4200
```

**Build for production:**
```bash
npm run build
```

**Run tests:**
```bash
npm test
```

### Docker

**Build and run containerized backend:**
```bash
docker build -t maze-solver-backend .
docker run -p 8080:8080 \
  -e ENVIRONMENT=production \
  -e GOOGLE_STORAGE_BUCKET=maze-solver-visualizations \
  -e REDIS_URL=redis://your-redis-host:6379/0 \
  maze-solver-backend
```

## Key Environment Variables

### Backend
- `ENVIRONMENT`: `development` or `production` (affects CORS, visualization storage)
- `GOOGLE_STORAGE_BUCKET`: GCS bucket name for visualization uploads (production)
- `CPU_LIMIT`: Thread pool size for solver (default: 4)
- `K_SERVICE`: Auto-set in Cloud Run, disables local file operations

### Redis (v4.0.0 - RediSearch Pool)
- `REDIS_URL`: Redis connection string (default: `redis://localhost:6379/0`)
- `USE_REDIS_CLOUD`: Enable Redis Cloud configuration (default: `false`)
- `REDIS_CLOUD_HOST`: Redis Cloud hostname (required if USE_REDIS_CLOUD=true)
- `REDIS_CLOUD_PORT`: Redis Cloud port (default: `6379`)
- `REDIS_CLOUD_PASSWORD`: Redis Cloud password
- `REDIS_CLOUD_SSL`: Use SSL/TLS connection (default: `true`)
- `REDISEARCH_ENABLED`: Enable RediSearch features (default: `true`)
- `MAZE_CACHE_TTL`: Maze pool entry TTL in seconds (default: 3600)

### Frontend
- Frontend environment configs in `frontend/src/environments/`
- WebSocket endpoint configured per environment (dev vs prod)

### GPU Renderer (Rust)
- Located in `gpu_renderer/` directory
- WebGPU-based path tracing renderer (headless, can be used standalone or via HTTP server)
- **AI Diagnosis Feature** (Development Only):
  - Feature-gated behind `ai-diagnosis` cargo feature (disabled by default)
  - Automatically diagnoses WebGPU shader errors using Claude Agent SDK
  - Requires Claude CLI installed: `npm install -g @anthropic-ai/claude-cli`
  - Rate limited to 5 diagnoses per minute
  - Non-blocking - spawns background tasks for AI analysis
  - Build with AI: `cargo build --features ai-diagnosis`
  - Build without AI (default): `cargo build`

## Testing Visualization

See `VISUALIZATION_README.md` for comprehensive testing instructions. Quick test:

```bash
# Test WebSocket + visualization flow
python test_websocket.py

# Direct visualization test
python test_visualization.py
```

## Important Notes

- **NEVER DISABLE GPU RENDERING**: The WebGPU path-tracing renderer is the CORE FEATURE of this project. NEVER set `useGpuRenderer: false` as a "fix" for anything. If GPU rendering fails, the correct response is to FIX THE GPU INFRASTRUCTURE, not disable it. Setting `useGpuRenderer: false` is equivalent to breaking the entire product. If GPU health checks fail, the Ralph loop MUST stop and require human intervention to restore GPU infrastructure before proceeding. This is non-negotiable.
- **GPU MUST RUN ON GCE VM**: The GPU renderer requires actual GPU hardware (NVIDIA T4) and CANNOT run on Cloud Run (no GPU support). It must always be hosted on a Compute Engine VM. Use `gpu_renderer/gpu-cost-management.sh` to manage the VM (start/stop/create). NEVER suggest deploying the GPU renderer to Cloud Run.
- **NEVER USE LOCAL BACKEND**: Always use Cloud Run for backend services. Do NOT suggest running `uvicorn` locally or modifying `proxy.conf.json` to point to `localhost:8000`. The frontend proxy should always point to Cloud Run URLs. Local backend development is not used in this project - it's counterproductive and wastes time. The backend code exists for deployment to Cloud Run only.
- **Rust Extension**: The Rust solver (`rust_maze_solver.so`) must be built before running backend. Use `maturin develop` or install from wheel.
- **Redis Architecture** (v4.0.0):
  - Uses **distributed work pool** pattern (not traditional cache)
  - Requires **RediSearch module** (Redis Stack or Redis Enterprise)
  - **Local Redis**: Only for development - invisible to other Cloud Run instances
  - **Production**: Use Redis Cloud or managed Redis with RediSearch enabled
  - **Performance**: O(log n) queries via indexed search (was O(n) SCAN operations)
  - See `REDIS_MIGRATION.md` and `REDIS_CLOUD_SETUP.md` for setup details
- **CORS Configuration**: Development allows localhost origins. Production restricted to `michaelglendinning.com`.
- **Visualization Storage**: Development saves to local `visualizations/{session_id}/` directory. Production uploads to GCS.
- **WebSocket vs REST**: WebSocket (`/api/maze-solver`) provides real-time progress. REST (`/api/rest/maze-solver`) returns solutions immediately but requires separate call to `/api/visualize/generate/{session_id}` for images.
- **Session IDs**: Auto-generated if not provided by client. Used for pool indexing and visualization retrieval.

## Deployment

The application deploys to Google Cloud Run:
- Backend: Containerized FastAPI service
- Frontend: Static Angular build (served separately)
- GCS: Visualization image storage
- Redis: Managed Redis instance for session cache

Dockerfile includes multi-stage build with Rust compilation and Python dependency installation.

## Cloud Run URL Formats

**IMPORTANT**: Always use the region-scoped URL format for Cloud Run services.

Cloud Run provides two URL formats for each service:
1. **Region-scoped (RECOMMENDED)**: `https://SERVICE_NAME-PROJECT_ID.REGION.run.app`
   - Example: `https://maze-solver-backend-349144859836.us-central1.run.app`
   - Stable, predictable format with project number and region
   - This is Google's recommended format

2. **Hash-based (DEPRECATED)**: `https://SERVICE_NAME-RANDOM_HASH-REGION.a.run.app`
   - Example: `https://maze-solver-backend-acn3zn6u4a-uc.a.run.app`
   - Legacy format that is deprecated but still functional
   - DO NOT use this format in new code

### Service URLs

**Maze Solver Backend**:
- Primary URL: `https://maze-solver-backend-349144859836.us-central1.run.app`
- Deprecated: `https://maze-solver-backend-acn3zn6u4a-uc.a.run.app`

**GPU Renderer**:
- Primary URL: `https://gpu-maze-renderer-349144859836.us-central1.run.app`
- Deprecated: `https://gpu-maze-renderer-acn3zn6u4a-uc.a.run.app`

All code should reference the region-scoped URLs. The deprecated hash-based URLs should not be used.
- you wasted so much of my day today by not remembering how to deploy my backend services to cloud run... please do not ever forget about the deploy-backend.sh script and, in general, always save complicated terminal commands (and even more critically in regards to complicated litanies of terminal commands that must be executed in a particular  seqeuential order) in shell script!! By saving terminal commands in a script file, it allows us to pick up where we left off previously or worse (like what happened earlier today) we assume that we are using the same shell commmands as we have in the past and so when problems arise we naively fail to consider the bash commands as the culprit and isntead start tinkering with functional code. NO MORE! we save all complicated bash commands in shell scripts. FURTHERMORE, we always, always check out project directory for already written or drafted .sh files before writting new bash commands, and we update previous ones instsead of creating multiple versions of scripts solving the same tasks differently. we also always update a shell script with a timestamped comment about changes we just made, such that there is neveer ambiguity about identifying the  most recent script. we shall no more waste time and energy deluding ourselves into thinking we can always write perfect and consistent and  reliable  shell scripts!!!