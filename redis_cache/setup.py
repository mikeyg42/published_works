"""
Redis Cache Setup
Centralized setup and teardown for all Redis functionality

NOTE: This module is DEPRECATED. Use manager.py instead.
This file is kept for backward compatibility only.
"""
import asyncio
import logging
from typing import Optional, Any

from .manager import RedisServices, RedisManager
from .config import get_redis_config

logger = logging.getLogger(__name__)


# ==============================================================================
# DEPRECATED: Use RedisManager from manager.py instead
# ==============================================================================

# Global manager instance
_manager_instance: Optional[RedisManager] = None


# ==============================================================================
# PUBLIC API - Backward Compatibility Wrappers
# ==============================================================================

async def setup_redis() -> RedisServices:
    """
    DEPRECATED: Use RedisManager from manager.py instead.

    Initialize all Redis services for the application.
    This is a backward compatibility wrapper.

    Usage in FastAPI:
        async def lifespan(app: FastAPI):
            # Startup
            redis_services = await setup_redis()
            app.state.cache = redis_services.cache
            app.state.rate_limiter = redis_services.rate_limiter
            app.state.maze_cache = redis_services.maze_cache
            yield
            # Shutdown
            await teardown_redis()
    """
    global _manager_instance
    logger.warning(
        "setup_redis() from setup.py is deprecated. "
        "Use RedisManager from manager.py instead."
    )

    if _manager_instance is None:
        _manager_instance = RedisManager(get_redis_config())
        await _manager_instance.initialize()

    return _manager_instance.services


async def teardown_redis():
    """
    DEPRECATED: Use RedisManager.shutdown() instead.
    Shutdown all Redis services.
    """
    global _manager_instance
    logger.warning(
        "teardown_redis() from setup.py is deprecated. "
        "Use RedisManager.shutdown() instead."
    )

    if _manager_instance:
        await _manager_instance.shutdown()
        _manager_instance = None


async def get_redis_health() -> dict:
    """
    DEPRECATED: Use RedisManager.get_stats() instead.
    Get health status of Redis services.
    """
    global _manager_instance
    logger.warning(
        "get_redis_health() from setup.py is deprecated. "
        "Use RedisManager.get_stats() instead."
    )

    if _manager_instance:
        return await _manager_instance.get_stats()

    return {"error": "Redis manager not initialized"}


# ==============================================================================
# CONVENIENCE FUNCTIONS - Backward Compatibility
# ==============================================================================

async def get_cache():
    """
    DEPRECATED: Access via RedisManager.services.cache instead.
    Get the cache instance if available.
    """
    global _manager_instance
    if _manager_instance and _manager_instance.services.is_available:
        return _manager_instance.services.cache
    return None


async def get_rate_limiter():
    """
    DEPRECATED: Access via RedisManager.services.rate_limiter instead.
    Get the rate limiter instance if available.
    """
    global _manager_instance
    if _manager_instance and _manager_instance.services.is_available:
        return _manager_instance.services.rate_limiter
    return None


async def get_maze_cache():
    """
    DEPRECATED: Access via RedisManager.services.maze_cache instead.
    Get the maze cache instance if available.
    """
    global _manager_instance
    if _manager_instance and _manager_instance.services.is_available:
        return _manager_instance.services.maze_cache
    return None
