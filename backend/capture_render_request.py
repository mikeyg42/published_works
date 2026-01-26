#!/usr/bin/env python3
"""
Capture real render requests for testing and validation.

This utility intercepts actual render requests flowing through the system
and saves them to disk for use in end-to-end tests, benchmarks, and debugging.

Usage:
    # As a decorator in backend code:
    @capture_render_request("/tmp/render_request_{session_id}.json")
    async def call_rust_gpu_renderer(...):
        ...

    # As a standalone CLI to capture from logs:
    python capture_render_request.py --listen --port 3031 --save-dir ./test_data

    # Or manually from a running backend:
    curl http://localhost:8000/api/debug/last-render-request > test_request.json
"""

import json
import os
import sys
from datetime import datetime
from pathlib import Path
from typing import Optional, Any, Dict
from functools import wraps
import logging

logger = logging.getLogger(__name__)

# Global storage for last request (useful for debug endpoints)
_LAST_RENDER_REQUEST: Optional[Dict[str, Any]] = None


def capture_render_request(filepath_template: str = None, also_log: bool = True):
    """
    Decorator that captures render request parameters to a file.

    Args:
        filepath_template: Path template, can include {session_id}, {timestamp}
        also_log: Whether to also log the request to logger

    Example:
        @capture_render_request("/tmp/render_req_{session_id}.json")
        async def call_rust_gpu_renderer(maze_data, solution_data, session_id):
            ...
    """
    def decorator(func):
        @wraps(func)
        async def wrapper(*args, **kwargs):
            # Extract request data from function arguments
            request_data = _extract_request_data(func, args, kwargs)

            # Store globally for debug endpoint
            global _LAST_RENDER_REQUEST
            _LAST_RENDER_REQUEST = request_data

            # Save to file if template provided
            if filepath_template:
                filepath = filepath_template.format(
                    session_id=request_data.get('session_id', 'unknown'),
                    timestamp=datetime.now().strftime('%Y%m%d_%H%M%S')
                )
                _save_request(request_data, filepath)

            # Log if requested
            if also_log:
                logger.info(
                    f"Captured render request: "
                    f"session={request_data.get('session_id')}, "
                    f"cells={len(request_data.get('maze_data', {}).get('cells', []))}, "
                    f"size={request_data.get('width')}x{request_data.get('height')}@{request_data.get('samples')}"
                )

            # Call original function
            return await func(*args, **kwargs)

        return wrapper
    return decorator


def _extract_request_data(func, args, kwargs) -> Dict[str, Any]:
    """Extract render request data from function call."""
    import inspect

    sig = inspect.signature(func)
    bound_args = sig.bind(*args, **kwargs)
    bound_args.apply_defaults()

    # Extract common parameters
    request_data = {}

    for param_name in ['maze_data', 'solution_data', 'session_id', 'width', 'height', 'samples']:
        if param_name in bound_args.arguments:
            value = bound_args.arguments[param_name]
            # Convert non-serializable objects
            if hasattr(value, 'dict'):  # Pydantic models
                request_data[param_name] = value.dict()
            elif hasattr(value, '__dict__'):  # Regular objects
                request_data[param_name] = value.__dict__
            else:
                request_data[param_name] = value

    # Add metadata
    request_data['_captured_at'] = datetime.now().isoformat()
    request_data['_function'] = func.__name__

    return request_data


def _save_request(request_data: Dict[str, Any], filepath: str):
    """Save request data to JSON file."""
    os.makedirs(os.path.dirname(filepath) or '.', exist_ok=True)

    with open(filepath, 'w') as f:
        json.dump(request_data, f, indent=2, default=str)

    logger.info(f"Render request saved to {filepath}")


def load_request(filepath: str) -> Dict[str, Any]:
    """Load a captured request for replay."""
    with open(filepath, 'r') as f:
        return json.load(f)


def get_last_request() -> Optional[Dict[str, Any]]:
    """Get the most recently captured request (for debug endpoints)."""
    return _LAST_RENDER_REQUEST


# CLI for capturing from a proxy server
def main():
    import argparse
    import asyncio
    from aiohttp import web

    parser = argparse.ArgumentParser(description='Capture render requests')
    parser.add_argument('--listen', action='store_true', help='Start proxy server to capture requests')
    parser.add_argument('--port', type=int, default=3031, help='Proxy server port')
    parser.add_argument('--upstream', default='http://localhost:3030', help='Upstream GPU renderer URL')
    parser.add_argument('--save-dir', default='./captured_requests', help='Directory to save requests')
    parser.add_argument('--replay', help='Replay a captured request file')

    args = parser.parse_args()

    if args.replay:
        # Replay mode
        request_data = load_request(args.replay)
        print(f"Loaded request from {args.replay}")
        print(json.dumps(request_data, indent=2))
        return

    if args.listen:
        # Proxy server mode
        async def proxy_render_request(request):
            import aiohttp

            # Capture incoming request
            body = await request.json()

            # Save to file
            timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
            session_id = body.get('session_id', 'unknown')
            filepath = os.path.join(args.save_dir, f"request_{session_id}_{timestamp}.json")

            body['_captured_at'] = datetime.now().isoformat()
            body['_source'] = 'proxy'
            _save_request(body, filepath)

            # Forward to upstream
            try:
                async with aiohttp.ClientSession() as session:
                    async with session.post(
                        f"{args.upstream}/render",
                        json=body,
                        timeout=aiohttp.ClientTimeout(total=120)
                    ) as resp:
                        response_data = await resp.json()
                        return web.json_response(response_data, status=resp.status)
            except Exception as e:
                logger.error(f"Proxy error: {e}")
                return web.json_response({'error': str(e)}, status=500)

        app = web.Application()
        app.router.add_post('/render', proxy_render_request)

        print(f"🎥 Capture proxy listening on http://localhost:{args.port}")
        print(f"   Forwarding to: {args.upstream}")
        print(f"   Saving requests to: {args.save_dir}")
        print(f"\nConfigure backend to use: http://localhost:{args.port}")

        web.run_app(app, host='0.0.0.0', port=args.port)
    else:
        parser.print_help()


if __name__ == '__main__':
    logging.basicConfig(level=logging.INFO)
    main()
