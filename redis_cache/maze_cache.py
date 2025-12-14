"""
Refactored Maze Pool with RediSearch
Replaces the O(n) SCAN-based approach with O(log n) indexed queries.

Key changes from original:
1. Renamed from MazeCache → MazePool (semantic accuracy)
2. Uses RediSearch for multi-field range queries
3. Single indexed query replaces multiple SCAN operations
4. Atomic pop operation (find + delete in one transaction)

CRITICAL: Maze Access Control
The pool enforces a two-phase access control to prevent device self-reuse:
1. Embargo Period (default 10 min after creation):
   - NO device (regardless of fingerprint) can query the maze
   - Prevents immediate reuse by anyone
2. After Embargo:
   - Only devices with DIFFERENT fingerprints can query
   - Device that created the maze can NEVER get it back
3. Device Fingerprint:
   - Based on IP + Accept-Language (NOT User-Agent)
   - Browser changes don't affect device identity
"""

import hashlib
import json
import math
import time
import logging
from dataclasses import dataclass, asdict
from typing import Dict, List, Optional, Tuple, Any
import redis.asyncio as redis
from redis.commands.search.field import NumericField, TagField
from redis.commands.search.index_definition import IndexDefinition, IndexType
from redis.commands.search.query import Query

from .config import RedisConfig, get_redis_config

logger = logging.getLogger(__name__)

# ==============================================================================
# CONFIGURATION CONSTANTS
# ==============================================================================

MIN_HEX_RADIUS = 8.0
MAX_HEX_RADIUS = 75.0
BASE_PADDING = 15
PADDING_VARIANCE = 5
DEFAULT_TTL = 604800  # 1 week (7 days)
SQRT3 = math.sqrt(3)
HEX_ROW_VERTICAL_SPACING_FACTOR = 0.75

# RediSearch index name
MAZE_INDEX = "maze_pool_idx"


# ==============================================================================
# DATA STRUCTURES
# ==============================================================================

@dataclass
class CanvasRange:
    """Canvas size range that a pooled maze can support"""
    min_width: int
    max_width: int
    min_height: int
    max_height: int

    def contains(self, width: int, height: int) -> bool:
        return (
            self.min_width <= width <= self.max_width and
            self.min_height <= height <= self.max_height
        )


@dataclass
class MazeMetadata:
    """Metadata for a pooled maze - stored in Redis HASH"""
    session_id: str
    rows: int
    cols: int
    original_hex_radius: float
    min_width: int
    max_width: int
    min_height: int
    max_height: int
    device_hash: str
    created_at: float
    padding_used: int
    solution_count: int
    complexity_score: float


# ==============================================================================
# HEXAGON MATH (unchanged from original)
# ==============================================================================

class HexagonMath:
    @staticmethod
    def radius_to_width(radius: float) -> float:
        return radius * SQRT3

    @staticmethod
    def width_to_radius(width: float) -> float:
        return width / SQRT3

    @staticmethod
    def radius_to_height(radius: float) -> float:
        return radius * 2.0

    @staticmethod
    def calculate_canvas_width(cols: int, hex_radius: float, padding: int) -> int:
        hex_width = HexagonMath.radius_to_width(hex_radius)
        required_width = (cols + 0.5) * hex_width + (2 * padding)
        return int(round(required_width))

    @staticmethod
    def calculate_canvas_height(rows: int, hex_radius: float, padding: int) -> int:
        hex_height = HexagonMath.radius_to_height(hex_radius)
        vertical_spacing = hex_height * HEX_ROW_VERTICAL_SPACING_FACTOR
        required_height = rows * vertical_spacing + (2 * padding)
        return int(round(required_height))

    @staticmethod
    def calculate_optimal_hex_radius(
        target_width: int,
        target_height: int,
        rows: int,
        cols: int,
        padding: int
    ) -> float:
        available_width = target_width - (2 * padding)
        width_based_radius = HexagonMath.width_to_radius(available_width / (cols + 0.5))
        
        available_height = target_height - (2 * padding)
        vertical_spacing_needed = available_height / rows
        height_based_radius = vertical_spacing_needed / (2 * HEX_ROW_VERTICAL_SPACING_FACTOR)
        
        optimal_radius = min(width_based_radius, height_based_radius)
        return max(MIN_HEX_RADIUS, min(MAX_HEX_RADIUS, optimal_radius))


# ==============================================================================
# MAIN POOL CLASS
# ==============================================================================

class MazePool:
    """
    Maze pool using RediSearch for efficient multi-field queries.

    Key improvements over original MazeCache:
    - O(log n) queries instead of O(n) SCAN operations
    - Single query replaces scan + filter + metadata fetch
    - Atomic pop operation prevents race conditions
    """

    def __init__(self, redis_client: redis.Redis, config: Optional[RedisConfig] = None):
        self.redis = redis_client
        self._config = config or get_redis_config()
        self._min_age_seconds = self._config.cache_exclusion_min_age_seconds
        self._index_created = False

    async def ensure_index(self) -> None:
        """Create RediSearch index if it doesn't exist"""
        if self._index_created:
            return
        
        try:
            # Check if index exists
            try:
                await self.redis.ft(MAZE_INDEX).info()
                self._index_created = True
                return
            except redis.ResponseError:
                pass  # Index doesn't exist, create it
            
            # Define schema
            schema = (
                NumericField("min_width", sortable=True),
                NumericField("max_width", sortable=True),
                NumericField("min_height", sortable=True),
                NumericField("max_height", sortable=True),
                TagField("device_hash"),
                NumericField("created_at", sortable=True),
            )
            
            # Create index on HASH keys with prefix "maze:meta:"
            definition = IndexDefinition(
                prefix=["maze:meta:"],
                index_type=IndexType.HASH
            )
            
            await self.redis.ft(MAZE_INDEX).create_index(
                schema,
                definition=definition
            )
            
            self._index_created = True
            logger.info(f"Created RediSearch index: {MAZE_INDEX}")
            
        except Exception as e:
            logger.error(f"Failed to create RediSearch index: {e}")
            raise

    def _generate_device_hash(self, request_info: Dict[str, str]) -> str:
        """
        Device-stable hash for cache exclusion.
        - Do NOT include User-Agent (browser changes shouldn't change identity).
        - Only use stable-ish signals: IP + Accept-Language (+ optional client header)
        """
        ip = request_info.get("ip") or "unknown"
        accept_language = request_info.get("accept_language") or "unknown"
        # Optional: extra bit from client header, if present
        device_fp = request_info.get("device_fingerprint") or ""
        fingerprint = f"{ip}:{accept_language}:{device_fp}"
        return hashlib.sha256(fingerprint.encode()).hexdigest()[:16]

    def _calculate_canvas_range(self, rows: int, cols: int, padding: int) -> CanvasRange:
        """Calculate the range of canvas sizes this maze can support"""
        return CanvasRange(
            min_width=HexagonMath.calculate_canvas_width(cols, MIN_HEX_RADIUS, padding),
            max_width=HexagonMath.calculate_canvas_width(cols, MAX_HEX_RADIUS, padding),
            min_height=HexagonMath.calculate_canvas_height(rows, MIN_HEX_RADIUS, padding),
            max_height=HexagonMath.calculate_canvas_height(rows, MAX_HEX_RADIUS, padding)
        )

    async def add_maze(
        self,
        session_id: str,
        maze_data: Dict[str, Any],
        solutions: List[List[str]],
        request_info: Dict[str, str],
        ttl: int = DEFAULT_TTL
    ) -> bool:
        """
        Add maze to pool with indexed metadata.
        """
        await self.ensure_index()
        
        try:
            dimensions = maze_data.get('dimensions', {})
            rows = dimensions.get('rows', 0)
            cols = dimensions.get('cols', 0)

            if rows <= 0 or cols <= 0:
                logger.warning(f"Invalid maze dimensions: {rows}x{cols}")
                return False

            # Only cache mazes with non-empty solutions
            if not solutions or len(solutions) == 0 or all(len(path) == 0 for path in solutions):
                logger.warning(f"Refusing to cache maze {session_id} with no valid solution paths")
                return False
            
            padding = BASE_PADDING + (hash(session_id) % (2 * PADDING_VARIANCE + 1)) - PADDING_VARIANCE
            hex_width = dimensions.get('hexWidth', 0)
            original_hex_radius = HexagonMath.width_to_radius(hex_width) if hex_width > 0 else MIN_HEX_RADIUS
            
            canvas_range = self._calculate_canvas_range(rows, cols, padding)
            device_hash = self._generate_device_hash(request_info)
            created_at = time.time()
            
            # Calculate complexity score
            components = maze_data.get('components', [])
            total_path_length = sum(len(path) for path in solutions) if solutions else 0
            complexity_score = min(50, len(components) * 5) + min(50, total_path_length / max(1, len(solutions)) * 2)
            
            # Store metadata in HASH (indexed by RediSearch)
            meta_key = f"maze:meta:{session_id}"
            meta_data = {
                "session_id": session_id,
                "rows": rows,
                "cols": cols,
                "original_hex_radius": original_hex_radius,
                "min_width": canvas_range.min_width,
                "max_width": canvas_range.max_width,
                "min_height": canvas_range.min_height,
                "max_height": canvas_range.max_height,
                "device_hash": device_hash,
                "created_at": created_at,
                "padding_used": padding,
                "solution_count": len(solutions),
                "complexity_score": complexity_score
            }
            
            # Store maze data separately
            data_key = f"maze:data:{session_id}"
            maze_payload = json.dumps({
                'maze_data': maze_data,
                'solutions': solutions
            })
            
            # Atomic pipeline
            pipe = self.redis.pipeline()
            pipe.hset(meta_key, mapping=meta_data)
            pipe.expire(meta_key, ttl)
            pipe.set(data_key, maze_payload, ex=ttl)
            await pipe.execute()
            
            logger.info(
                f"Added maze {session_id} to pool: {rows}x{cols} grid, "
                f"range {canvas_range.min_width}-{canvas_range.max_width}x"
                f"{canvas_range.min_height}-{canvas_range.max_height}"
            )
            
            return True
            
        except Exception as e:
            logger.error(f"Error adding maze {session_id}: {e}")
            return False

    async def pop_compatible_maze(
        self,
        target_width: int,
        target_height: int,
        request_info: Dict[str, str],
        min_age_seconds: Optional[int] = None
    ) -> Optional[Tuple[Dict[str, Any], List[List[str]], float]]:
        """
        Find and remove a compatible maze from the pool.

        Returns (maze_data, solutions, optimal_hex_radius) or None if no match found.

        This is an atomic "pop" operation - the maze is removed from the pool
        once retrieved, preventing duplicate consumption.

        Enforces embargo period and device exclusion:
        - Embargo period (default 10 min): NO ONE can query the maze
        - After embargo: Only devices with DIFFERENT fingerprints can query
        - Matching fingerprint: NEVER can query their own maze
        """
        await self.ensure_index()

        # Use instance config default if not specified
        if min_age_seconds is None:
            min_age_seconds = self._min_age_seconds

        device_hash = self._generate_device_hash(request_info)
        max_created_at = time.time() - min_age_seconds
        
        try:
            # Build RediSearch query
            # Find mazes where:
            # - min_width <= target_width <= max_width
            # - min_height <= target_height <= max_height
            # - device_hash != requesting device
            # - created_at < max_created_at (at least min_age_seconds old)
            query_str = (
                f"@min_width:[-inf {target_width}] "
                f"@max_width:[{target_width} +inf] "
                f"@min_height:[-inf {target_height}] "
                f"@max_height:[{target_height} +inf] "
                f"-@device_hash:{{{device_hash}}} "
                f"@created_at:[-inf {max_created_at}]"
            )
            
            query = (
                Query(query_str)
                .sort_by("created_at", asc=False)
                .paging(0, 1)
                .dialect(2)
            )

            result = await self.redis.ft(MAZE_INDEX).search(query)
            
            if not result.docs:
                logger.debug(f"No compatible maze found for {target_width}x{target_height}")
                return None
            
            # Get the match
            doc = result.docs[0]
            session_id = doc.session_id
            
            # Calculate optimal hex size
            optimal_hex_radius = HexagonMath.calculate_optimal_hex_radius(
                target_width, target_height,
                int(doc.rows), int(doc.cols),
                int(doc.padding_used)
            )
            
            # Atomic: Get data and delete both keys
            meta_key = f"maze:meta:{session_id}"
            data_key = f"maze:data:{session_id}"
            
            pipe = self.redis.pipeline()
            pipe.get(data_key)
            pipe.delete(meta_key, data_key)
            results = await pipe.execute()
            
            maze_json = results[0]
            if not maze_json:
                logger.warning(f"Maze data missing for {session_id}")
                return None
            
            payload = json.loads(maze_json)
            
            logger.info(f"Popped maze {session_id} for {target_width}x{target_height}")
            
            return (
                payload['maze_data'],
                payload['solutions'],
                optimal_hex_radius
            )
            
        except Exception as e:
            logger.error(f"Error finding compatible maze: {e}")
            return None

    async def get_pool_stats(self) -> Dict[str, Any]:
        """Get pool statistics"""
        try:
            # Count total pooled mazes
            query = Query("*").paging(0, 0).dialect(2)  # Just get count
            result = await self.redis.ft(MAZE_INDEX).search(query)

            return {
                "total_pooled_mazes": result.total,
                "index_name": MAZE_INDEX
            }

        except Exception as e:
            logger.error(f"Error getting pool stats: {e}")
            return {"error": str(e)}

    async def cleanup_old_entries(self, max_age_seconds: int = 86400) -> int:
        """
        Clean up maze entries older than max_age_seconds.
        Returns number of entries cleaned up.
        """
        try:
            cutoff_time = time.time() - max_age_seconds
            query_str = f"@created_at:[-inf {cutoff_time}]"
            query = Query(query_str).paging(0, 1000).dialect(2)  # Batch delete

            result = await self.redis.ft(MAZE_INDEX).search(query)

            if not result.docs:
                return 0

            # Delete in pipeline
            pipe = self.redis.pipeline()
            for doc in result.docs:
                session_id = doc.session_id
                pipe.delete(f"maze:meta:{session_id}", f"maze:data:{session_id}")

            await pipe.execute()

            count = len(result.docs)
            logger.info(f"Cleaned up {count} old maze entries")
            return count

        except Exception as e:
            logger.error(f"Error cleaning up old entries: {e}")
            return 0

    # ==============================================================================
    # BACKWARD COMPATIBILITY METHODS
    # ==============================================================================

    async def cache_maze(
        self,
        session_id: str,
        maze_data: Dict[str, Any],
        solutions: List[List[str]],
        request_info: Dict[str, str],
        ttl: int = DEFAULT_TTL
    ) -> bool:
        """
        Backward compatibility wrapper for add_maze().
        Deprecated: Use add_maze() instead.
        """
        logger.debug("cache_maze() is deprecated. Use add_maze() instead.")
        return await self.add_maze(session_id, maze_data, solutions, request_info, ttl)

    async def find_compatible_mazes(
        self,
        target_width: int,
        target_height: int,
        request_info: Dict[str, str],
        max_results: int = 10
    ) -> List[Tuple[MazeMetadata, float, float]]:
        """
        Backward compatibility method that returns compatible mazes WITHOUT removing them.

        DEPRECATED: This defeats the purpose of the pool pattern.
        Use pop_compatible_maze() instead for proper producer-consumer semantics.

        Returns list of (metadata, optimal_hex_radius, quality_score) tuples.

        Enforces embargo period and device exclusion:
        - Embargo period (default 10 min): NO ONE can query the maze
        - After embargo: Only devices with DIFFERENT fingerprints can query
        - Matching fingerprint: NEVER can query their own maze
        """
        logger.warning(
            "find_compatible_mazes() is deprecated and defeats the pool pattern. "
            "Use pop_compatible_maze() instead."
        )

        await self.ensure_index()
        device_hash = self._generate_device_hash(request_info)

        # Enforce embargo period - no one can get mazes younger than this
        max_created_at = time.time() - self._min_age_seconds

        try:
            # Build RediSearch query (similar to pop, but don't delete)
            # CRITICAL: Both device exclusion AND embargo period must be enforced
            query_str = (
                f"@min_width:[-inf {target_width}] "
                f"@max_width:[{target_width} +inf] "
                f"@min_height:[-inf {target_height}] "
                f"@max_height:[{target_height} +inf] "
                f"-@device_hash:{{{device_hash}}} "
                f"@created_at:[-inf {max_created_at}]"
            )

            query = (
                Query(query_str)
                .sort_by("created_at", asc=False)
                .paging(0, max_results)
                .dialect(2)
            )
            result = await self.redis.ft(MAZE_INDEX).search(query)

            compatible = []
            for doc in result.docs:
                optimal_hex_radius = HexagonMath.calculate_optimal_hex_radius(
                    target_width, target_height,
                    int(doc.rows), int(doc.cols),
                    int(doc.padding_used)
                )

                # Create metadata object
                metadata = MazeMetadata(
                    session_id=doc.session_id,
                    rows=int(doc.rows),
                    cols=int(doc.cols),
                    original_hex_radius=float(doc.original_hex_radius),
                    min_width=int(doc.min_width),
                    max_width=int(doc.max_width),
                    min_height=int(doc.min_height),
                    max_height=int(doc.max_height),
                    device_hash=doc.device_hash,
                    created_at=float(doc.created_at),
                    padding_used=int(doc.padding_used),
                    solution_count=int(doc.solution_count),
                    complexity_score=float(doc.complexity_score)
                )

                # Simple quality score (recency-based for now)
                age_hours = (time.time() - float(doc.created_at)) / 3600
                quality_score = 100 * max(0, 1 - age_hours / 24)

                compatible.append((metadata, optimal_hex_radius, quality_score))

            return compatible

        except Exception as e:
            logger.error(f"Error finding compatible mazes: {e}")
            return []

    async def retrieve_maze_data(self, session_id: str) -> Optional[Dict[str, Any]]:
        """
        Retrieve maze data WITHOUT removing it from pool.

        DEPRECATED: This defeats the purpose of the pool pattern.
        Use pop_compatible_maze() for proper producer-consumer semantics.
        """
        logger.warning(
            "retrieve_maze_data() is deprecated and defeats the pool pattern. "
            "Use pop_compatible_maze() instead."
        )

        try:
            data_key = f"maze:data:{session_id}"
            data = await self.redis.get(data_key)

            if not data:
                return None

            return json.loads(data)

        except Exception as e:
            logger.error(f"Error retrieving maze data: {e}")
            return None

    async def get_cache_stats(self) -> Dict[str, Any]:
        """
        Backward compatibility wrapper for get_pool_stats().
        Deprecated: Use get_pool_stats() instead.
        """
        return await self.get_pool_stats()


# ==============================================================================
# FACTORY FUNCTION
# ==============================================================================

async def create_maze_pool(redis_client: redis.Redis) -> MazePool:
    """Factory function to create a MazePool instance"""
    config = get_redis_config()
    pool = MazePool(redis_client, config=config)
    await pool.ensure_index()
    return pool


# ==============================================================================
# BACKWARD COMPATIBILITY
# ==============================================================================

# Alias MazeCache -> MazePool for backward compatibility
MazeCache = MazePool


async def create_maze_cache(redis_client: redis.Redis) -> MazePool:
    """
    Factory function for backward compatibility.
    Deprecated: Use create_maze_pool() instead.
    """
    logger.warning("create_maze_cache() is deprecated. Use create_maze_pool() instead.")
    return await create_maze_pool(redis_client)
