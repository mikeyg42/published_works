"""
Main FastAPI application for Backend Service #1
Properly integrated with consolidated Redis cache module
"""
from fastapi import FastAPI, APIRouter, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from fastapi.websockets import WebSocket
from fastapi.responses import JSONResponse
from starlette.websockets import WebSocketDisconnect
from contextlib import asynccontextmanager
import json
import time
import datetime
import asyncio
import logging
import httpx
import subprocess
from pathlib import Path
from typing import Optional, Dict, Any, List
import uuid

# ========== REDIS IMPORTS ==========
from redis_cache import (
    setup_redis,
    teardown_redis,
    get_redis_health,
    create_rate_limit_middleware,
    create_cache_headers_middleware,
    create_redis_health_middleware,
    CacheQueryRequest,
    CacheQueryResponse,
    CacheStatsResponse,
)

# ========== BACKEND IMPORTS ==========
from backend.config import settings  # App config (NO Redis settings)
from backend.solver.maze_solver import MazeSolver
from backend.utils.maze_generator import generate_maze
from backend.models import (
    # These are backend-specific models only
    MazeSolveRequest,
    MazeSolveResponse,
    StreamlinedRequest,
    StreamlinedResponse,
    HealthCheckResponse,
    ErrorResponse,
)


def round_floats_to_int(obj: Any) -> Any:
    """
    Recursively round all float values to integers in a nested dict/list structure.
    Pixel coordinates must be integers (discrete units).
    Uses round() which is safe: round(int) == int, so double-rounding is fine.
    """
    if isinstance(obj, dict):
        return {k: round_floats_to_int(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [round_floats_to_int(item) for item in obj]
    elif isinstance(obj, float):
        return round(obj)
    else:
        return obj

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)


# ========== UTILITY FUNCTIONS ==========

def extract_request_info(http_request: Request, device_fingerprint: Optional[str] = None) -> Dict[str, str]:
    """
    Extract request information for Redis cache operations.

    Args:
        http_request: FastAPI Request object
        device_fingerprint: Optional device fingerprint from request body/model

    Returns:
        Dictionary with ip, accept_language, and device_fingerprint
    """
    # Extract IP address (handle X-Forwarded-For for proxies)
    forwarded_for = http_request.headers.get("X-Forwarded-For")
    if forwarded_for:
        ip = forwarded_for.split(",")[0].strip()
    elif http_request.client:
        ip = http_request.client.host
    else:
        ip = "unknown"

    # Extract Accept-Language header
    accept_language = http_request.headers.get("Accept-Language", "unknown")

    # Extract X-Device-Fingerprint header (fallback to provided value or "default")
    device_fp = http_request.headers.get("X-Device-Fingerprint")
    if not device_fp:
        device_fp = device_fingerprint or "default"

    return {
        "ip": ip,
        "accept_language": accept_language,
        "device_fingerprint": device_fp,
    }


@asynccontextmanager
async def lifespan(app: FastAPI):
    """
    Application lifespan manager - handles startup and shutdown
    RALPH[myj:12] Added timeout protection for cold start initialization
    """
    # ========== STARTUP ==========
    startup_start_time = time.time()
    try:
        logger.info("="*50)
        logger.info("Starting Backend Service #1")
        logger.info(f"Startup timestamp: {datetime.datetime.utcnow().isoformat()}")
        logger.info("="*50)

        # RALPH[myj:12] Initialize Redis services with timeout protection
        redis_init_start = time.time()
        logger.info("[STARTUP] Step 1/3: Initializing Redis services...")
        try:
            # 30-second timeout for Redis initialization to prevent cold start hang
            redis_services = await asyncio.wait_for(
                setup_redis(),
                timeout=30.0
            )
            redis_init_duration = time.time() - redis_init_start
            logger.info(f"[STARTUP] Redis initialization completed in {redis_init_duration:.2f}s")

            # Store Redis services in app state
            app.state.redis = redis_services
            app.state.cache = redis_services.cache
            app.state.rate_limiter = redis_services.rate_limiter
            app.state.maze_cache = redis_services.maze_cache

            # Log Redis status
            if redis_services.is_available:
                logger.info("✅ Redis services initialized successfully")
            else:
                logger.warning("⚠️ Redis unavailable - running in degraded mode")

        except asyncio.TimeoutError:
            # RALPH[myj:12] Graceful degradation on Redis timeout
            redis_init_duration = time.time() - redis_init_start
            logger.warning(f"[STARTUP] Redis initialization timed out after {redis_init_duration:.2f}s")
            logger.warning("⚠️ Continuing startup without Redis (degraded mode)")

            # Initialize app state with None values for graceful degradation
            app.state.redis = None
            app.state.cache = None
            app.state.rate_limiter = None
            app.state.maze_cache = None

        except Exception as e:
            redis_init_duration = time.time() - redis_init_start
            logger.error(f"[STARTUP] Redis initialization failed after {redis_init_duration:.2f}s: {e}")
            logger.warning("⚠️ Continuing startup without Redis (degraded mode)")

            # Initialize app state with None values for graceful degradation
            app.state.redis = None
            app.state.cache = None
            app.state.rate_limiter = None
            app.state.maze_cache = None

        # RALPH[myj:12] Initialize maze solver with timeout protection
        solver_init_start = time.time()
        logger.info("[STARTUP] Step 2/3: Initializing maze solver...")
        try:
            app.state.maze_solver = MazeSolver()
            # 15-second timeout for queue processor initialization
            await asyncio.wait_for(
                app.state.maze_solver.start_queue_processor(),
                timeout=15.0
            )
            solver_init_duration = time.time() - solver_init_start
            logger.info(f"[STARTUP] Maze solver initialized in {solver_init_duration:.2f}s")
            logger.info("✅ Maze solver initialized")

        except asyncio.TimeoutError:
            solver_init_duration = time.time() - solver_init_start
            logger.error(f"[STARTUP] Maze solver initialization timed out after {solver_init_duration:.2f}s")
            raise RuntimeError("Maze solver initialization timeout - critical service failure")

        except Exception as e:
            solver_init_duration = time.time() - solver_init_start
            logger.error(f"[STARTUP] Maze solver initialization failed after {solver_init_duration:.2f}s: {e}")
            raise

        # RALPH[myj:12] Final startup summary
        total_startup_duration = time.time() - startup_start_time
        logger.info("="*50)
        logger.info(f"[STARTUP] Step 3/3: All services started successfully")
        logger.info(f"[STARTUP] Total startup time: {total_startup_duration:.2f}s")
        logger.info(f"[STARTUP] Timestamp: {datetime.datetime.utcnow().isoformat()}")
        logger.info("="*50)

    except Exception as e:
        total_startup_duration = time.time() - startup_start_time
        logger.error(f"[STARTUP] Failed to initialize services after {total_startup_duration:.2f}s: {e}")
        raise
    
    yield  # Application runs here
    
    # ========== SHUTDOWN ==========
    try:
        logger.info("="*50)
        logger.info("Shutting down Backend Service #1")
        logger.info("="*50)
        
        # Stop maze solver
        if hasattr(app.state, 'maze_solver'):
            await app.state.maze_solver.stop_queue_processor()
            logger.info("✅ Maze solver stopped")
        
        # Shutdown Redis services
        await teardown_redis()
        logger.info("✅ Redis services shut down")
        
        logger.info("="*50)
        logger.info("All services shut down successfully")
        logger.info("="*50)
        
    except Exception as e:
        logger.error(f"Error during shutdown: {e}")


# Create FastAPI app with lifespan
app = FastAPI(
    title=settings.API_TITLE,
    description=settings.API_DESCRIPTION,
    version=settings.API_VERSION,
    lifespan=lifespan,
    root_path=""  # Important for Cloud Run
)

# ========== MIDDLEWARE SETUP ==========
# Order matters! Add middleware in reverse order of execution

# 1. CORS middleware (should be one of the first to execute)
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=True,
    allow_methods=["GET", "POST", "OPTIONS", "HEAD"],
    allow_headers=settings.CORS_ALLOW_HEADERS,
    expose_headers=settings.CORS_EXPOSE_HEADERS,
)

# 2. Trusted Host middleware (security)
app.add_middleware(
    TrustedHostMiddleware,
    allowed_hosts=settings.TRUSTED_HOSTS,
)

# 3. Redis-specific middleware (from redis_cache module)
app.add_middleware(create_rate_limit_middleware())
app.add_middleware(create_cache_headers_middleware())
app.add_middleware(create_redis_health_middleware())

# 4. Security Headers Middleware (general security)
@app.middleware("http")
async def add_security_headers(request, call_next):
    """Add security headers to all responses"""
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["X-XSS-Protection"] = "1; mode=block"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    response.headers["X-Request-ID"] = request.headers.get("X-Request-ID", str(uuid.uuid4()))
    return response

# 5. Request Logging Middleware (observability)
@app.middleware("http")
async def log_requests(request, call_next):
    """Log all incoming requests and responses"""
    # Skip logging for health checks
    if request.url.path in ["/health", "/metrics"]:
        return await call_next(request)
    
    start_time = time.time()
    
    # Log request
    logger.info(
        f"Request: {request.method} {request.url.path} "
        f"from {request.client.host if request.client else 'unknown'}"
    )
    
    # Process request
    response = await call_next(request)
    
    # Calculate duration
    duration = time.time() - start_time
    
    # Log response
    logger.info(
        f"Response: {request.method} {request.url.path} "
        f"status={response.status_code} duration={duration:.3f}s"
    )
    
    # Add timing header
    response.headers["X-Process-Time"] = f"{duration:.3f}"
    
    return response

# ========== BACKEND COORDINATION ==========

async def warmup_gpu_vm():
    """
    Trigger GPU VM warmup via Cloud Function proxy.
    This is fire-and-forget - we don't wait for the result.
    Call this early in maze generation to overlap VM startup with maze work.

    The Cloud Function will:
    1. Check if VM is stopped
    2. Start the VM if needed
    3. Return immediately (doesn't wait for full health)

    CHANGE LOG:
    2026-01-18: Added for cost optimization - start VM while doing maze work
    """
    warmup_url = f"{settings.GPU_PROXY_URL}/warmup"

    # GESTALT[gpu-infra:1]: ARCHITECTURE BOUNDARIES [P3] - Warmup called unconditionally
    # FIX: Consider adding config flag (USE_GPU_RENDERER) to skip warmup when GPU disabled
    try:
        async with httpx.AsyncClient() as client:
            # Fire and forget - short timeout, we don't care about the response
            response = await client.post(warmup_url, timeout=5.0)
            if response.status_code == 200:
                result = response.json()
                logger.info(f"GPU warmup triggered: VM status={result.get('vm_status', 'unknown')}")
            else:
                logger.warning(f"GPU warmup returned status {response.status_code}")
    except httpx.TimeoutException:
        # Timeout is fine - warmup continues in background
        logger.info("GPU warmup request sent (timeout ok - continues in background)")
    except httpx.ConnectError:
        logger.warning("GPU proxy unavailable - warmup skipped")
    except Exception as e:
        # Don't let warmup failures affect maze generation
        logger.warning(f"GPU warmup error (non-critical): {e}")


def trigger_gpu_warmup_background():
    """
    Fire off GPU warmup as a background task.
    This ensures we don't block the main request flow.
    """
    try:
        asyncio.create_task(warmup_gpu_vm())
        logger.info("GPU warmup task created")
    except Exception as e:
        logger.warning(f"Failed to create GPU warmup task: {e}")


async def call_rust_gpu_renderer(
    session_id: str,
    maze_data: dict,
    solution_data: list,
    width: int = 1920,
    height: int = 1080
) -> Optional[Dict[str, Any]]:
    """
    Call Rust GPU renderer to generate frames for the solved maze.

    Args:
        session_id: Unique session identifier
        maze_data: Full maze data structure
        solution_data: Solution paths from solver
        width: Render width in pixels
        height: Render height in pixels

    Returns:
        Dict with task_id and stream_url, or None if renderer unavailable
    """
    rust_url = "http://localhost:3030/render"
    timeout_seconds = 10.0

    try:
        async with httpx.AsyncClient() as client:
            logger.info(f"Calling Rust GPU renderer for session {session_id}")

            response = await client.post(
                rust_url,
                json={
                    "session_id": session_id,
                    "maze_data": maze_data,
                    "solution_paths": solution_data,
                    "width": width,
                    "height": height,
                    "samples": 512  # Lower samples for faster rendering
                },
                timeout=timeout_seconds
            )

            if response.status_code == 200:
                result = response.json()
                logger.info(f"Rust renderer accepted task: {result.get('task_id')}")
                return result
            else:
                logger.error(f"Rust renderer returned status {response.status_code}")
                return None

    except httpx.ConnectError:
        logger.warning("Rust GPU renderer unavailable (connection refused)")
        return None
    except httpx.TimeoutException:
        logger.warning(f"Rust GPU renderer timeout after {timeout_seconds}s")
        return None
    except Exception as e:
        logger.error(f"Error calling Rust GPU renderer: {e}")
        return None

# ========== API ROUTES ==========

router = APIRouter()


@router.get("/")
async def root():
    """Root endpoint - redirects to docs"""
    return {"message": "Maze Solver API", "docs": "/docs"}


async def _perform_health_check() -> HealthCheckResponse:
    """
    Shared health check logic
    RALPH[myj:12] Handle graceful degradation when Redis is unavailable
    """
    # RALPH[myj:12] Safely check Redis health with timeout
    try:
        redis_health = await asyncio.wait_for(
            get_redis_health(),
            timeout=5.0  # Don't let health check hang
        )
        redis_available = redis_health.get("available", False)
    except asyncio.TimeoutError:
        logger.warning("[HEALTH] Redis health check timed out")
        redis_available = False
    except Exception as e:
        logger.warning(f"[HEALTH] Redis health check failed: {e}")
        redis_available = False

    # Determine overall health based on Redis availability
    if redis_available:
        status = "healthy"
        redis_status = "healthy"
    else:
        status = "degraded"  # App still works without Redis
        redis_status = "unavailable"

    return HealthCheckResponse(
        status=status,
        timestamp=datetime.datetime.utcnow().isoformat(),
        version=settings.API_VERSION,
        details={
            "redis": redis_status,
            "maze_solver": "healthy",
        }
    )


@router.get("/health", response_model=HealthCheckResponse)
async def health_check():
    """Health check endpoint (legacy path for backward compatibility)"""
    return await _perform_health_check()


@router.get("/api/health", response_model=HealthCheckResponse)
async def api_health_check():
    """
    Health check endpoint with /api prefix
    RALPH[eqa:1] Added to match frontend health check path (/api/health)
    """
    return await _perform_health_check()


@router.post("/api/cache/query", response_model=CacheQueryResponse)
async def query_cache(request: CacheQueryRequest, http_request: Request):
    """
    Query for compatible cached mazes based on canvas dimensions.
    """
    # Check if maze cache is available
    if not app.state.maze_cache:
        # Return empty results if cache unavailable (graceful degradation)
        return CacheQueryResponse(
            cache_hits=[],
            count=0,
            message="Cache service temporarily unavailable"
        )

    try:
        # Extract request info from HTTP headers and request body
        request_info = extract_request_info(http_request, request.device_fingerprint)
        
        # Query compatible mazes
        compatible_mazes = await app.state.maze_cache.find_compatible_mazes(
            target_width=request.target_width,
            target_height=request.target_height,
            request_info=request_info,
            max_results=request.max_results,
        )
        
        # Format response
        cache_hits = []
        for maze_data, solutions in compatible_mazes:
            dimensions = maze_data.get('dimensions', {})
            cache_hits.append({
                "rows": dimensions.get('rows', 0),
                "cols": dimensions.get('cols', 0),
                "hexWidth": dimensions.get('hexWidth', 0),
                "hexHeight": dimensions.get('hexHeight', 0),
                "solution_count": len([s for s in solutions if s]),
                "resized_for_canvas": f"{request.target_width}x{request.target_height}",
            })
        
        return CacheQueryResponse(
            cache_hits=cache_hits,
            count=len(cache_hits),
            message=f"Found {len(cache_hits)} compatible cached maze(s)",
        )
        
    except Exception as e:
        logger.error(f"Cache query error: {e}")
        # Return empty results on error (graceful degradation)
        return CacheQueryResponse(
            cache_hits=[],
            count=0,
            message="Cache query failed"
        )


@router.get("/api/cache/stats", response_model=CacheStatsResponse)
async def get_cache_stats():
    """Get comprehensive cache statistics"""
    if not app.state.maze_cache:
        raise HTTPException(
            status_code=503,
            detail="Cache service not available"
        )
    
    try:
        stats = await app.state.maze_cache.get_cache_stats()
        
        # Add rate limiter stats if available
        if app.state.rate_limiter:
            rl_stats = await app.state.rate_limiter.get_stats()
            stats.update({"rate_limiter": rl_stats})
        
        return CacheStatsResponse(**stats)
        
    except Exception as e:
        logger.error(f"Cache stats error: {e}")
        raise HTTPException(
            status_code=500,
            detail=f"Failed to get cache stats: {str(e)}"
        )


@router.post("/api/maze-solver", response_model=MazeSolveResponse)
@router.post("/api/rest/maze-solver", response_model=MazeSolveResponse)
async def solve_maze(request: MazeSolveRequest, http_request: Request):
    """
    Solve a maze with the DFS algorithm.
    If components are empty, generates a new maze first.
    Optionally caches the solution if Redis is available.
    """
    try:
        # IMMEDIATELY trigger GPU VM warmup in background
        # This starts the VM while we do maze generation (overlaps startup time)
        # 2026-01-18: Added for cost optimization
        trigger_gpu_warmup_background()

        # Generate session ID if not provided
        if not request.session_id:
            request.session_id = f"solve_{int(time.time() * 1000)}_{uuid.uuid4().hex[:8]}"

        # Initialize raw_generator_output (may be populated if generating new maze)
        raw_generator_output = None

        # Generate maze if components are empty
        if not request.components or len(request.components) == 0:
            logger.info(f"Components empty, generating new maze for session {request.session_id}")

            # Use canvas dimensions if provided, otherwise use dimensions to calculate
            canvas_width = request.canvas_width or (request.dimensions.get('cols', 20) * 50)
            canvas_height = request.canvas_height or (request.dimensions.get('rows', 15) * 50)

            try:
                maze_data = await generate_maze(canvas_width, canvas_height)
                logger.info(f"✅ Maze generated with {len(maze_data.get('components', []))} components")

                # Store raw generator output
                raw_generator_output = maze_data

                # Update request with generated maze data
                request.components = maze_data.get('components', [])
                request.dimensions = maze_data.get('dimensions', request.dimensions)
            except Exception as e:
                logger.error(f"Maze generation failed: {e}")
                raise HTTPException(
                    status_code=500,
                    detail=f"Maze generation failed: {str(e)}"
                )

        # Solve the maze
        # RALPH[myj:15] Add logging around solver call
        logger.info(f"[SOLVER] Starting solver for {len(request.components)} components")
        solver_data = request.dict()
        # TEMPORARY FIX: Skip Rust solver due to thread pool initialization issue
        # The Rust module tries to build_global() thread pool which can only be called once
        solver_data['skip_rust'] = True
        logger.info(f"[SOLVER] Calling maze_solver.solve_maze()...")
        result = await app.state.maze_solver.solve_maze(
            solver_data,
            websocket=None,
            direct=True
        )
        logger.info(f"[SOLVER] Solver returned: {result.get('type', 'unknown')} with {len(result.get('data', []))} paths")

        # Extract solution paths from result
        solution_paths = result.get("data", [])

        # Extract dimensions - handle both formats from generator
        dimensions = request.dimensions

        # If dimensions has rows/cols, use them directly
        if 'rows' in dimensions and 'cols' in dimensions:
            rows = int(dimensions['rows'])
            cols = int(dimensions['cols'])
        else:
            # Otherwise, infer from components (adjacency list)
            # Parse hex IDs like "hex_5_3" to find max row and col
            max_row = 0
            max_col = 0
            for component in request.components:
                for hex_id in component.keys():
                    # hex_id format: "hex_ROW_COL"
                    parts = hex_id.split('_')
                    if len(parts) == 3 and parts[0] == 'hex':
                        try:
                            row = int(parts[1])
                            col = int(parts[2])
                            max_row = max(max_row, row)
                            max_col = max(max_col, col)
                        except ValueError:
                            pass
            rows = max_row + 1  # +1 because rows are 0-indexed
            cols = max_col + 1

        logger.info(f"✅ Solved maze: {len(solution_paths)} paths, {rows}x{cols}, {len(request.components)} components")

        # Try to cache if Redis is available
        if app.state.maze_cache and app.state.cache:
            try:
                # Extract request info from HTTP headers and request body
                request_info = extract_request_info(http_request, request.device_fingerprint)

                maze_structure = {
                    "components": request.components,
                    "dimensions": {"rows": rows, "cols": cols},  # Use extracted rows/cols, not raw dimensions
                    "session_id": request.session_id
                }

                await app.state.maze_cache.cache_maze(
                    session_id=request.session_id,
                    maze_data=maze_structure,
                    solutions=solution_paths,
                    request_info=request_info
                )
                logger.info(f"Cached solution for session {request.session_id}")
            except Exception as e:
                # Caching failure shouldn't break the response
                logger.warning(f"Failed to cache solution: {e}")

        # Round all float values in raw_generator_output to integers (pixels are discrete)
        # Safe to double-round: round(int) == int
        if raw_generator_output:
            raw_generator_output = round_floats_to_int(raw_generator_output)

        return MazeSolveResponse(
            session_id=request.session_id,
            solution_paths=solution_paths,
            components=request.components,
            rows=rows,
            cols=cols,
            raw_generator_output=raw_generator_output,
            solve_time_ms=result.get("solve_time_ms")
        )
        
    except Exception as e:
        logger.error(f"Maze solving error: {e}")
        raise HTTPException(
            status_code=500,
            detail=f"Maze solving failed: {str(e)}"
        )


@router.websocket("/api/maze-solver")
async def websocket_maze_solver(websocket: WebSocket):
    """WebSocket endpoint for real-time maze solving with GPU renderer coordination"""
    await websocket.accept()
    logger.info(f"WebSocket connection established")

    try:
        while True:
            # Receive request from frontend (canvas dimensions, no maze data yet)
            request = await websocket.receive_json()

            # Generate session ID
            session_id = request.get('session_id', f"ws_{int(time.time() * 1000)}")
            logger.info(f"Processing maze for session: {session_id}")

            # Extract canvas dimensions
            canvas_width = request.get('canvas_width', 800)
            canvas_height = request.get('canvas_height', 600)

            # Step 1: Generate maze using TypeScript generator
            try:
                logger.info(f"Generating maze: {canvas_width}x{canvas_height}")
                maze_data = await generate_maze(canvas_width, canvas_height)
                logger.info(f"✅ Maze generated with {len(maze_data.get('components', []))} components")
            except Exception as e:
                logger.error(f"Maze generation failed: {e}")
                await websocket.send_json({
                    "type": "generation_error",
                    "error": str(e),
                    "session_id": session_id
                })
                continue

            # Add session_id to maze_data for solver
            maze_data['session_id'] = session_id

            # Step 2: Solve maze with WebSocket for real-time updates
            result = await app.state.maze_solver.solve_maze(
                maze_data,
                websocket=websocket,
                direct=False
            )

            # If maze was solved successfully, coordinate with Rust GPU renderer
            if result and result.get("type") == "websocket_handled":
                logger.info(f"Maze solved, coordinating with GPU renderer...")

                # Call Rust GPU renderer
                render_result = await call_rust_gpu_renderer(
                    session_id=session_id,
                    maze_data=result.get("maze_data", {}),
                    solution_data=result.get("solution_data", []),
                    width=1920,
                    height=1080
                )

                if render_result:
                    # Notify frontend that rendering started
                    await websocket.send_json({
                        "type": "rendering_started",
                        "session_id": session_id,
                        "task_id": render_result.get("task_id"),
                        "stream_url": "ws://localhost:3030/stream",
                        "message": "GPU rendering started - connect to stream for frames"
                    })
                    logger.info(f"GPU rendering initiated for session {session_id}")
                else:
                    # Rust renderer unavailable - send warning but continue
                    await websocket.send_json({
                        "type": "rendering_unavailable",
                        "session_id": session_id,
                        "message": "GPU renderer unavailable - maze solved but no animation"
                    })
                    logger.warning(f"GPU renderer unavailable for session {session_id}")

    except WebSocketDisconnect:
        logger.info("WebSocket disconnected")
    except Exception as e:
        logger.error(f"WebSocket error: {e}")
        try:
            await websocket.send_json({"error": str(e)})
            await websocket.close()
        except:
            pass  # WebSocket already closed


@router.websocket("/api/maze-solver-simple")
async def simple_maze_provider(websocket: WebSocket):
    """
    Simple WebSocket endpoint that generates and solves mazes without Redis caching.
    Used for testing and development.
    """
    await websocket.accept()
    logger.info("Simple maze provider WebSocket connection established")

    try:
        while True:
            # Receive request
            request = await websocket.receive_json()
            logger.info(f"Received request: {request}")

            # Extract dimensions
            canvas_width = request.get('canvas_width', 800)
            canvas_height = request.get('canvas_height', 600)
            session_id = request.get('session_id', str(uuid.uuid4()))

            # Send processing started
            await websocket.send_json({
                "type": "processing_started",
                "session_id": session_id,
                "message": "Generating maze and solving..."
            })

            # Create simple test maze data
            test_maze_data = {
                'components': [
                    # Simple 4-node component
                    {
                        '1': ['2', '3'],
                        '2': ['1', '4'],
                        '3': ['1', '4'],
                        '4': ['2', '3']
                    }
                ],
                'dimensions': {'rows': max(10, canvas_height // 50), 'cols': max(10, canvas_width // 50)}
            }

            # Initialize solver
            solver = MazeSolver()

            # Solve the maze
            try:
                result = await solver.solve_maze(test_maze_data, direct=True)

                if result and result.get("type") == "solution":
                    # Send solution
                    await websocket.send_json({
                        "type": "solution",
                        "session_id": session_id,
                        "maze_data": test_maze_data,
                        "solution_paths": result.get("data", []),
                        "message": f"Found {len(result.get('data', []))} solution paths"
                    })
                else:
                    await websocket.send_json({
                        "type": "error",
                        "session_id": session_id,
                        "message": "Failed to solve maze"
                    })

            except Exception as e:
                logger.error(f"Maze solving error: {e}")
                await websocket.send_json({
                    "type": "error",
                    "session_id": session_id,
                    "message": f"Solver error: {str(e)}"
                })

    except Exception as e:
        logger.error(f"Simple WebSocket error: {e}")
        await websocket.close()
        while True:
            # Receive maze request
            request = await websocket.receive_json()
            logger.info(f"Received maze request: {request.get('type', 'unknown')}")

            if request.get("type") == "get_maze":
                session_id = request.get('session_id', str(uuid.uuid4()))

                # Check Redis cache using existing system (device fingerprinting + canvas size)
                cached_maze = None
                if app.state.maze_cache:
                    try:
                        # Create request info for existing cache system
                        request_info = {
                            "device_fingerprint": request.get("device_fingerprint", "unknown"),
                            "ip": "stateless_ws",
                            "user_agent": request.get("user_agent", ""),
                            "accept_language": request.get("accept_language", ""),
                        }

                        # Use existing cache lookup logic - find compatible mazes
                        compatible_mazes = await app.state.maze_cache.find_compatible_mazes(
                            target_width=request.get("canvas_width", 1024),
                            target_height=request.get("canvas_height", 768),
                            request_info=request_info,
                            max_results=1  # Just need one compatible maze
                        )

                        if compatible_mazes:
                            # Get the best matching maze (first result)
                            maze_data, solutions = compatible_mazes[0]
                            cached_data = {
                                "maze_data": maze_data,
                                "solution_data": solutions,
                                "solutions": solutions  # Backup key
                            }
                        else:
                            cached_data = None

                        if cached_data:
                            cached_maze = cached_data
                            logger.info(f"Cache hit for session {session_id}")

                    except Exception as e:
                        logger.warning(f"Cache lookup failed: {e}, generating new maze")

                if cached_maze:
                    # Return cached maze + solution
                    await websocket.send_json({
                        "type": "maze_ready",
                        "session_id": session_id,
                        "maze_data": cached_maze.get("maze_data"),
                        "solution_data": cached_maze.get("solution_data", cached_maze.get("solutions")),
                        "cache_hit": True
                    })

                else:
                    # Generate new maze + solution using existing solver
                    try:
                        logger.info(f"Generating new maze for session {session_id}")

                        # Create maze request in expected format
                        maze_request = {
                            "canvas_width": request.get("canvas_width", 1024),
                            "canvas_height": request.get("canvas_height", 768),
                            "complexity": request.get("complexity", 0.7),
                            "session_id": session_id,
                            "device_fingerprint": request.get("device_fingerprint", "unknown")
                        }

                        # Use existing streamlined generation (bypasses WebSocket queue)
                        result = await app.state.maze_solver.solve_maze(
                            maze_request,
                            websocket=None,
                            direct=True
                        )

                        if result and result.get("type") == "solution":
                            # Cache the new result using existing system
                            if app.state.maze_cache:
                                try:
                                    request_info = {
                                        "device_fingerprint": request.get("device_fingerprint", "unknown"),
                                        "ip": "stateless_ws",
                                        "user_agent": request.get("user_agent", ""),
                                        "accept_language": request.get("accept_language", ""),
                                    }

                                    await app.state.maze_cache.cache_maze(
                                        session_id=session_id,
                                        maze_data=result.get("maze_data"),
                                        solutions=result.get("data"),
                                        request_info=request_info
                                    )

                                except Exception as e:
                                    logger.warning(f"Failed to cache new maze: {e}")

                            # Return new maze + solution
                            await websocket.send_json({
                                "type": "maze_ready",
                                "session_id": session_id,
                                "maze_data": result.get("maze_data"),
                                "solution_data": result.get("data"),
                                "cache_hit": False
                            })
                        else:
                            # Generation failed
                            await websocket.send_json({
                                "type": "error",
                                "message": "Failed to generate maze and solution"
                            })

                    except Exception as e:
                        logger.error(f"Maze generation error: {e}")
                        await websocket.send_json({
                            "type": "error",
                            "message": f"Maze generation failed: {str(e)}"
                        })
            else:
                await websocket.send_json({
                    "type": "error",
                    "message": f"Unknown request type: {request.get('type')}"
                })

    except WebSocketDisconnect:
        logger.info("Stateless maze provider WebSocket disconnected")
    except Exception as e:
        logger.error(f"Stateless WebSocket error: {e}")
        try:
            await websocket.send_json({
                "type": "error",
                "message": str(e)
            })
        except:
            pass  # Connection might be closed
        finally:
            try:
                await websocket.close()
            except:
                pass


@router.post("/api/streamlined", response_model=StreamlinedResponse)
async def streamlined_maze_generation(request: StreamlinedRequest):
    """
    Streamlined endpoint: generates maze and sends to GPU renderer.
    This is the main endpoint for the full maze generation pipeline.
    """
    session_id = f"streamlined_{int(time.time() * 1000)}_{uuid.uuid4().hex[:8]}"
    
    try:
        # Step 1: Generate maze using TypeScript generator
        logger.info(f"Generating maze for canvas {request.canvas_width}x{request.canvas_height}")
        
        # Path to TypeScript maze generator
        script_dir = Path(__file__).parent / "backend" / "maze_generator"
        ts_script = script_dir / "generateMaze.ts"
        
        if not ts_script.exists():
            raise HTTPException(
                status_code=500,
                detail="Maze generator script not found"
            )
        
        # Execute TypeScript maze generator
        cmd = [
            "node", "-r", "ts-node/register",
            str(ts_script),
            str(request.canvas_width),
            str(request.canvas_height)
        ]
        
        result = subprocess.run(
            cmd,
            cwd=str(script_dir),
            capture_output=True,
            text=True,
            timeout=30
        )
        
        if result.returncode != 0:
            raise HTTPException(
                status_code=500,
                detail=f"Maze generation failed: {result.stderr}"
            )
        
        # Parse maze data
        maze_data = json.loads(result.stdout.strip())
        
        # Step 2: Solve the maze
        # Convert to solver format
        components = []  # Convert maze_data to components format
        solver_data = {
            "components": components,
            "dimensions": maze_data["dimensions"],
            "session_id": session_id,
            "device_fingerprint": request.device_fingerprint,
        }
        
        solve_result = await app.state.maze_solver.solve_maze(
            solver_data,
            websocket=None,
            direct=True
        )
        
        # Step 3: Cache if available
        if app.state.cache:
            try:
                cache_data = {
                    "maze_data": maze_data,
                    "solution": solve_result,
                    "canvas_size": {
                        "width": request.canvas_width,
                        "height": request.canvas_height
                    },
                    "timestamp": int(time.time())
                }
                
                await app.state.cache.set(
                    f"maze:{session_id}",
                    cache_data,
                    ttl=3600
                )
            except Exception as e:
                logger.warning(f"Failed to cache maze: {e}")
        
        # Step 4: Send to GPU renderer
        gpu_request = {
            "session_id": session_id,
            "maze_data": maze_data,
            "solutions": solve_result.get("data", []),
            "width": request.canvas_width,
            "height": request.canvas_height,
        }
        
        async with httpx.AsyncClient(timeout=60.0) as client:
            gpu_response = await client.post(
                f"{settings.GPU_RENDERER_URL}/render",
                json=gpu_request
            )
            
            if gpu_response.status_code != 200:
                raise HTTPException(
                    status_code=502,
                    detail="GPU renderer service error"
                )
            
            gpu_result = gpu_response.json()
        
        return StreamlinedResponse(
            session_id=session_id,
            status="queued",
            message="Maze generated and sent to GPU renderer",
            render_task_id=gpu_result.get("task_id"),
            stream_url=gpu_result.get("stream_url"),
            status_url=f"{settings.GPU_RENDERER_URL}/status/{gpu_result.get('task_id')}",
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Streamlined generation error: {e}")
        raise HTTPException(
            status_code=500,
            detail="Maze generation failed"
        )


# Include router
app.include_router(router)


# ========== ERROR HANDLERS ==========

@app.exception_handler(HTTPException)
async def http_exception_handler(request, exc):
    """Custom HTTP exception handler"""
    return JSONResponse(
        status_code=exc.status_code,
        content={
            "error": exc.detail,
            "status_code": exc.status_code,
            "timestamp": datetime.datetime.utcnow().isoformat(),
            "path": request.url.path,
        }
    )


@app.exception_handler(Exception)
async def general_exception_handler(request, exc):
    """Catch-all exception handler"""
    logger.error(f"Unhandled exception: {exc}", exc_info=True)
    return JSONResponse(
        status_code=500,
        content={
            "error": "Internal server error",
            "status_code": 500,
            "timestamp": datetime.datetime.utcnow().isoformat(),
            "path": request.url.path,
        }
    )


if __name__ == "__main__":
    import uvicorn
    
    uvicorn.run(
        "main:app",
        host="0.0.0.0",
        port=8080,
        reload=False,
        log_level="info",
    )
