"""
Maze Generator Utility
Calls the Node.js/TypeScript maze generator subprocess
"""
import subprocess
import json
import os
from pathlib import Path
import logging
import asyncio

logger = logging.getLogger(__name__)

async def generate_maze(canvas_width: int, canvas_height: int, rows: int = None, cols: int = None) -> dict:
    """
    Generate a maze using the TypeScript generator

    Args:
        canvas_width: Canvas width in pixels
        canvas_height: Canvas height in pixels
        rows: Optional number of rows (auto-calculated if not provided)
        cols: Optional number of columns (auto-calculated if not provided)

    Returns:
        dict: Maze data with adjacency lists and dimensions

    Raises:
        RuntimeError: If maze generation fails
    """
    # RALPH[myj:15] Diagnostic: Check Node.js availability on first call
    if not hasattr(generate_maze, '_node_checked'):
        try:
            node_check = await asyncio.create_subprocess_exec(
                'node', '--version',
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE
            )
            node_stdout, node_stderr = await asyncio.wait_for(node_check.communicate(), timeout=5.0)
            node_version = node_stdout.decode().strip() if node_stdout else "unknown"
            logger.info(f"[MAZE_GEN] Node.js check: {node_version}")
            generate_maze._node_checked = True
        except Exception as e:
            logger.error(f"[MAZE_GEN] Node.js not available: {e}")
            raise RuntimeError(f"Node.js is not installed or not accessible: {e}")

    try:
        # Path to the maze generator - prefer precompiled JS, fall back to wrapper
        backend_dir = Path(__file__).parent.parent
        compiled_path = backend_dir / "maze_generation_ts" / "dist" / "maze-generator.js"
        wrapper_path = backend_dir / "maze_generation_ts" / "maze-generator-wrapper.js"

        # Use compiled JS in production (faster - no ts-node overhead)
        # Fall back to wrapper for local dev if dist doesn't exist
        if compiled_path.exists():
            generator_path = compiled_path
            logger.debug("Using precompiled maze generator")
        elif wrapper_path.exists():
            generator_path = wrapper_path
            logger.warning("Using ts-node wrapper (slower) - run 'npm run build' in maze_generation_ts for better performance")
        else:
            raise RuntimeError(f"Maze generator not found at {compiled_path} or {wrapper_path}")

        # Build command
        cmd = ["node", str(generator_path), str(canvas_width), str(canvas_height)]
        if rows and cols:
            cmd.extend([str(rows), str(cols)])

        logger.info(f"Generating maze: {canvas_width}x{canvas_height} (rows={rows}, cols={cols})")

        # RALPH[myj:15] Enhanced logging for subprocess diagnostics
        logger.info(f"[MAZE_GEN] Starting subprocess: {' '.join(cmd)}")
        logger.info(f"[MAZE_GEN] Working directory: {backend_dir / 'maze_generation_ts'}")
        logger.info(f"[MAZE_GEN] Generator path exists: {generator_path.exists()}")

        # Run the generator with a timeout (use asyncio subprocess for async compatibility)
        process = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            cwd=backend_dir / "maze_generation_ts"
        )

        logger.info(f"[MAZE_GEN] Process started with PID: {process.pid}")

        try:
            logger.info(f"[MAZE_GEN] Waiting for process to complete (20s timeout)...")
            stdout, stderr = await asyncio.wait_for(process.communicate(), timeout=20.0)
            result_stdout = stdout.decode() if stdout else ""
            result_stderr = stderr.decode() if stderr else ""
            logger.info(f"[MAZE_GEN] Process completed with return code: {process.returncode}")
            logger.info(f"[MAZE_GEN] Stdout length: {len(result_stdout)} bytes")
            logger.info(f"[MAZE_GEN] Stderr length: {len(result_stderr)} bytes")
            if result_stderr:
                logger.warning(f"[MAZE_GEN] Stderr output: {result_stderr[:500]}")
        except asyncio.TimeoutError:
            logger.error(f"[MAZE_GEN] Process {process.pid} timed out after 20 seconds - killing")
            process.kill()
            await process.wait()
            error_msg = "Maze generation timed out after 20 seconds"
            logger.error(error_msg)
            raise RuntimeError(error_msg)

        if process.returncode != 0:
            error_msg = f"Maze generation failed (code {process.returncode}): {result_stderr}"
            logger.error(f"[MAZE_GEN] {error_msg}")
            raise RuntimeError(error_msg)

        # Parse the JSON output
        maze_data = json.loads(result_stdout)
        logger.info(f"✅ Maze generated successfully with {len(maze_data.get('components', []))} components")

        return maze_data

    except json.JSONDecodeError as e:
        error_msg = f"Failed to parse maze generator output: {e}"
        logger.error(error_msg)
        raise RuntimeError(error_msg)
    except Exception as e:
        error_msg = f"Unexpected error during maze generation: {e}"
        logger.error(error_msg)
        raise RuntimeError(error_msg)
