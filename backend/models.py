"""
Backend Models
Models specific to the maze solving backend service.
These models are for maze generation, solving, and GPU rendering.
NO Redis or cache-related models should be here.
"""
from pydantic import BaseModel, Field
from typing import List, Dict, Any, Optional
import datetime


# ==================== MAZE SOLVING MODELS ====================

class MazeSolveRequest(BaseModel):
    """
    Request model for maze solving endpoints

    You can either:
    1. Provide an EXISTING maze (components + dimensions) to solve
    2. Leave components EMPTY and provide canvas dimensions to GENERATE a new maze

    The backend will:
    - Generate a maze if components is empty
    - Solve the maze (either provided or generated)
    - Return the complete maze structure + solution paths
    """

    # ============================================================================
    # MAZE STRUCTURE - Adjacency list (REQUIRED but can be empty to generate)
    # ============================================================================
    # ADJACENCY LIST representation of the maze.
    #
    # If EMPTY: Backend will generate a new maze for you
    # If PROVIDED: Backend will solve your existing maze
    #
    # Format: List of dictionaries where each dict has ONE key-value pair:
    #   Key: hex cell ID (string like "hex_5_3")
    #   Value: list of connected neighbor hex IDs
    #
    # Example:
    #   [
    #     {"hex_0_0": ["hex_0_1", "hex_1_0"]},
    #     {"hex_0_1": ["hex_0_0", "hex_0_2"]}
    #   ]
    components: List[Dict[str, List[str]]] = Field(
        ...,
        description="Adjacency list of maze graph. Leave EMPTY ([]) to generate a new maze."
    )

    # ============================================================================
    # MAZE DIMENSIONS - Grid size (REQUIRED)
    # ============================================================================
    # Dictionary with "rows" and "cols" keys.
    #
    # If components is EMPTY: These dimensions determine the size of generated maze
    # If components is PROVIDED: These should match your maze dimensions
    #
    # Example: {"rows": 10, "cols": 15}
    dimensions: Dict[str, int] = Field(
        ...,
        description="Maze dimensions as dict with 'rows' and 'cols' keys. Example: {'rows': 10, 'cols': 15}"
    )

    # ============================================================================
    # SESSION ID - Optional tracking identifier
    # ============================================================================
    # If not provided, backend will auto-generate one
    session_id: Optional[str] = Field(
        None,
        description="Optional session ID for tracking. Auto-generated if not provided."
    )

    # ============================================================================
    # SOLVER OPTIONS
    # ============================================================================
    skip_rust: bool = Field(
        default=False,
        description="If true, skip Rust solver and use Python fallback (slower but more compatible)"
    )

    # ============================================================================
    # CANVAS DIMENSIONS - For maze generation (optional but recommended)
    # ============================================================================
    # These are used when components is EMPTY to determine how to size the generated maze.
    # The generator calculates appropriate rows/cols based on canvas size.
    #
    # If not provided, backend uses dimensions dict to estimate canvas size.
    device_fingerprint: Optional[str] = Field(
        default="default",
        description="Device fingerprint for analytics/caching"
    )
    canvas_width: Optional[int] = Field(
        None,
        description="Canvas width in pixels. Used to calculate maze size when generating."
    )
    canvas_height: Optional[int] = Field(
        None,
        description="Canvas height in pixels. Used to calculate maze size when generating."
    )


class MazeSolveResponse(BaseModel):
    """
    Response model for maze solving endpoints

    This response contains EVERYTHING needed to render and display a solved maze:
    1. The maze structure (adjacency list of hex cells)
    2. The solution paths through the maze
    3. The maze dimensions (rows x columns)
    4. Raw generator output for debugging
    """

    # ============================================================================
    # SESSION ID - Unique identifier for this maze solve request
    # ============================================================================
    session_id: str = Field(
        ...,
        description="Unique session ID for tracking this specific maze solve"
    )

    # ============================================================================
    # SOLUTION PATHS - The actual solution to the maze
    # ============================================================================
    # This is a LIST OF LISTS where each inner list is one complete path through the maze.
    # Each path is an ORDERED sequence of hex cell IDs from start to end.
    #
    # Example:
    #   [
    #     ["hex_0_0", "hex_0_1", "hex_0_2", "hex_1_2"],  # Path 1
    #     ["hex_5_5", "hex_5_6", "hex_6_6"]              # Path 2
    #   ]
    #
    # Each hex ID follows the format "hex_{row}_{col}"
    # The paths are ORDERED - traverse them in sequence to solve the maze
    solution_paths: List[List[str]] = Field(
        ...,
        description="List of solution paths. Each path is an ordered list of hex cell IDs from start to finish."
    )

    # ============================================================================
    # MAZE STRUCTURE - The adjacency list graph representing the maze
    # ============================================================================
    # This is the ADJACENCY LIST representation of the maze as a graph.
    # Each dictionary maps a hex cell ID to its list of connected neighbors.
    #
    # Format: List of dictionaries where each dict has ONE key-value pair:
    #   Key: hex cell ID (string like "hex_5_3")
    #   Value: list of connected neighbor hex IDs (strings)
    #
    # Example:
    #   [
    #     {"hex_0_0": ["hex_0_1", "hex_1_0"]},  # hex_0_0 connects to hex_0_1 and hex_1_0
    #     {"hex_0_1": ["hex_0_0", "hex_0_2"]},  # hex_0_1 connects to hex_0_0 and hex_0_2
    #     {"hex_1_0": ["hex_0_0", "hex_1_1"]}   # hex_1_0 connects to hex_0_0 and hex_1_1
    #   ]
    #
    # This tells you which hexagons are connected by open passages.
    # Use this to render the maze walls - if two hexes are NOT in each other's
    # neighbor lists, there is a wall between them.
    components: List[Dict[str, List[str]]] = Field(
        ...,
        description="Adjacency list of the maze graph. Each dict maps a hex ID to its connected neighbors."
    )

    # ============================================================================
    # MAZE DIMENSIONS - Grid size
    # ============================================================================
    # Number of ROWS (vertical dimension) in the hexagonal grid
    rows: int = Field(
        ...,
        description="Number of rows in the hexagonal maze grid (vertical dimension)"
    )

    # Number of COLUMNS (horizontal dimension) in the hexagonal grid
    cols: int = Field(
        ...,
        description="Number of columns in the hexagonal maze grid (horizontal dimension)"
    )

    # ============================================================================
    # RAW GENERATOR OUTPUT - For debugging generator vs solver issues
    # ============================================================================
    # This is the COMPLETE, UNMODIFIED output from the maze generator.
    # Use this to diagnose whether problems are in:
    #   - The generator (bad maze structure)
    #   - The solver (can't find paths)
    #   - The API formatting (data transformation issues)
    #
    # This should contain at minimum:
    #   - "components": the raw adjacency list
    #   - "dimensions": {"rows": N, "cols": M}
    #   - Any other metadata the generator produces
    raw_generator_output: Optional[Dict[str, Any]] = Field(
        None,
        description="Complete unadulterated output from maze generator. Use for debugging generator vs solver vs API issues."
    )

    # ============================================================================
    # TIMING - Performance metrics
    # ============================================================================
    solve_time_ms: Optional[float] = Field(
        None,
        description="Time taken to solve the maze in milliseconds (excludes generation time)"
    )


# ==================== STREAMLINED GENERATION MODELS ====================

class StreamlinedRequest(BaseModel):
    """Request model for streamlined maze generation endpoint"""
    canvas_width: int = Field(
        ..., 
        ge=100, 
        le=4000,
        description="Canvas width in pixels"
    )
    canvas_height: int = Field(
        ..., 
        ge=100, 
        le=4000,
        description="Canvas height in pixels"
    )
    device_fingerprint: str = Field(
        default="default",
        description="Device fingerprint for cache exclusion"
    )
    preferences: Optional[Dict[str, Any]] = Field(
        None,
        description="User preferences for maze generation"
    )
    complexity: Optional[str] = Field(
        default="medium",
        description="Maze complexity: easy, medium, hard"
    )


class StreamlinedResponse(BaseModel):
    """Response model for streamlined maze generation endpoint"""
    session_id: str = Field(..., description="Unique session ID")
    status: str = Field(
        ..., 
        description="Status: queued, rendering, complete, error"
    )
    message: str = Field(..., description="Human-readable status message")
    render_task_id: str = Field(
        ..., 
        description="GPU renderer task ID for tracking"
    )
    stream_url: Optional[str] = Field(
        None,
        description="URL for streaming rendered frames"
    )
    status_url: Optional[str] = Field(
        None,
        description="URL for polling render status"
    )


# ==================== HEALTH CHECK MODELS ====================

class HealthCheckResponse(BaseModel):
    """Response model for health check endpoint"""
    status: str = Field(
        ..., 
        description="Overall health: healthy, degraded, unhealthy"
    )
    timestamp: str = Field(..., description="ISO timestamp")
    version: str = Field(..., description="API version")
    details: Optional[Dict[str, str]] = Field(
        default_factory=dict,
        description="Component health details"
    )


# ==================== ERROR MODELS ====================

class ErrorResponse(BaseModel):
    """Standardized error response model"""
    error: str = Field(..., description="Error type or code")
    message: str = Field(..., description="Human-readable error message")
    status_code: int = Field(..., description="HTTP status code")
    timestamp: str = Field(
        default_factory=lambda: datetime.datetime.utcnow().isoformat(),
        description="ISO timestamp of error"
    )
    path: Optional[str] = Field(None, description="Request path that caused error")
    request_id: Optional[str] = Field(None, description="Request ID for tracking")


# ==================== WEBSOCKET MODELS ====================

class WebSocketMessage(BaseModel):
    """WebSocket message format"""
    type: str = Field(
        ..., 
        description="Message type: solve_request, progress, result, error"
    )
    data: Dict[str, Any] = Field(..., description="Message payload")
    timestamp: float = Field(
        default_factory=lambda: datetime.datetime.utcnow().timestamp(),
        description="Unix timestamp"
    )


class SolveProgress(BaseModel):
    """Progress update for maze solving"""
    session_id: str
    stage: str = Field(
        ..., 
        description="Current stage: parsing, solving, formatting"
    )
    progress: float = Field(
        ..., 
        ge=0, 
        le=100,
        description="Progress percentage"
    )
    message: str = Field(..., description="Progress message")


# ==================== GPU RENDERER MODELS ====================

class GPURendererRequest(BaseModel):
    """Request to GPU renderer service"""
    session_id: str
    maze_data: Dict[str, Any] = Field(
        ..., 
        description="Maze structure data"
    )
    solutions: List[List[str]] = Field(
        ..., 
        description="Solution paths"
    )
    width: int = Field(..., ge=100, le=4000)
    height: int = Field(..., ge=100, le=4000)
    samples: int = Field(default=256, description="Rendering samples")
    format: str = Field(default="png", description="Output format")


class GPURendererResponse(BaseModel):
    """Response from GPU renderer service"""
    task_id: str = Field(..., description="Rendering task ID")
    status: str = Field(..., description="Task status")
    stream_url: Optional[str] = Field(None, description="Streaming URL")
    result_url: Optional[str] = Field(None, description="Final result URL")
    estimated_time: Optional[float] = Field(
        None,
        description="Estimated completion time in seconds"
    )


# Export all models that should be available to main.py
__all__ = [
    # Maze solving
    "MazeSolveRequest",
    "MazeSolveResponse",
    
    # Streamlined generation
    "StreamlinedRequest",
    "StreamlinedResponse",
    
    # Health and errors
    "HealthCheckResponse",
    "ErrorResponse",
    
    # WebSocket
    "WebSocketMessage",
    "SolveProgress",
    
    # GPU Renderer
    "GPURendererRequest",
    "GPURendererResponse",
]
