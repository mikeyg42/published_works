#!/bin/bash

# Start Frontend Server Script
# Usage: ./start-frontend.sh
#
# CHANGELOG:
# 2026-06-26: Added proxy resolution, common local Node paths, and --no-ssl/--port
#             options for repeatable local browser verification.

set -e

echo "🎨 Starting Frontend Server..."

USE_SSL=true
PORT=4200

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-ssl)
            USE_SSL=false
            shift
            ;;
        --port)
            if [[ -z "${2:-}" ]]; then
                echo "❌ --port requires a port number."
                exit 1
            fi
            PORT="$2"
            shift 2
            ;;
        *)
            echo "❌ Unknown option: $1"
            echo "Usage: ./start-frontend.sh [--no-ssl] [--port PORT]"
            exit 1
            ;;
    esac
done

# Navigate to project root
cd "$(dirname "$0")"

# Navigate to frontend directory
cd frontend

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

if ! command -v npm >/dev/null 2>&1; then
    echo "❌ npm not found. Install Node.js/npm before starting the frontend."
    exit 1
fi

# Check if node_modules exists
if [ ! -d "node_modules" ]; then
    echo "❌ Node modules not found. Installing dependencies..."
    npm install
fi

PROXY_CONFIG="proxy.conf.cjs"
if [ ! -f "$PROXY_CONFIG" ]; then
    PROXY_CONFIG="proxy.conf.json"
fi

if [ ! -f "$PROXY_CONFIG" ]; then
    echo "❌ No frontend proxy config found. Expected proxy.conf.cjs or proxy.conf.json."
    exit 1
fi

# Start Angular development server with SSL
SERVE_ARGS=(--proxy-config "$PROXY_CONFIG" --port "$PORT")

if [[ "$USE_SSL" == true ]]; then
    SERVE_ARGS=(--ssl "${SERVE_ARGS[@]}")
    SERVER_URL="https://localhost:${PORT}"
else
    SERVE_ARGS=(--ssl=false "${SERVE_ARGS[@]}")
    SERVER_URL="http://localhost:${PORT}"
fi

echo "🔧 Starting Angular server on ${SERVER_URL} using ${PROXY_CONFIG}"
exec npx ng serve "${SERVE_ARGS[@]}"
