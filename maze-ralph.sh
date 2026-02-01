#!/bin/bash
# ═══════════════════════════════════════════════════════════════════════════════
# maze-ralph.sh - Multi-Agent Iterative Debugger (Sandboxed, No-Git Transactions)
# v3: Phase 0 preflight + multi-run eval + flake classification + progress scoring
#     + reviewer live streaming + schema-validated structured extraction
# v3.1 (2026-01-19): DRY improvements + plan mode + console overhaul
#     + CLAUDE.md context preamble injection (removed from agents)
#     + Plan mode (./maze-ralph.sh plan) - stops after analyst, outputs IMPLEMENTATION_PLAN.md
#     + Agent trimming: extracted taxonomies to .ralph/reference/*.md
#     + Shared GCP logs reference file
#     + Clean console output with color-coded sections and decision banners
#     + Context passed via temp files (not command-line args) to avoid ARG_MAX limits
# v3.2 (2026-01-25): Context efficiency + memory system + reduced overhead
#     + Cross-iteration memory (markdown) replaces iteration_history
#     + Compressed context preamble (only essential CLAUDE.md sections)
#     + Single-pass reviewer (removed extraction LLM call)
#     + Conditional gestalt/security reviews (skip for test-only changes)
#     + Memory tracks: tested hypotheses, kept fixes, failed approaches, do-not-retry
# v3.3 (2026-01-25): Structured failure feedback + declarative agent specs
#     + Failure feedback files (failure-feedback-N.md) - targeted guidance per iteration
#     + Clear feedback on KEEP (fresh context), preserve on REVERT (chain learning)
#     + Analyst receives specific "DO NOT" and "INVESTIGATE" guidance from reverted iterations
#     + Declarative agent specs (success criteria, not imperative steps)
# v3.4 (2026-01-25): Human-in-the-loop visual verification
#     + Audio notification + prompt on REVERT at Stage 6+ (visual rendering completed)
#     + Human describes what they see in screenshot (free text)
#     + Description saved to failure-feedback-N.md for analyst interpretation
#     + Analyst decides if description = pass/fail on next iteration
# ═══════════════════════════════════════════════════════════════════════════════
#
# Transaction substrate (NO git):
#   - Baseline lives in .ralph/baseline
#   - Each iteration runs in .ralph/work/<loop>-<iter>
#   - KEEP: promote sandbox → baseline
#   - REVERT: discard sandbox
#   - End: sync baseline → project root (so your working tree reflects the kept state)
#
# Major reliability upgrades:
#   - Phase 0 preflight distinguishes env issues from code issues
#   - Multi-run evaluation (majority rule) reduces flake thrash
#   - Flake classification + progress scoring adds a gradient
#   - Reviewer call streams to console (tee) + second call extracts strict JSON (schema)
#
# Requirements: bash, jq, rsync, curl, claude (Claude Code CLI)
#
# ═══════════════════════════════════════════════════════════════════════════════

set -u
IFS=$'\n\t'

# ──────────────────────────────────────────────────────────────────────────────
# DEFAULTS / CONFIG
# ──────────────────────────────────────────────────────────────────────────────

MAX_ITERATIONS="${MAX_ITERATIONS:-30}"
HEADED_FLAG=""
VISUAL_FLAG=""  # Visual verification (Stage 7) - requires GEMINI_API_KEY
USE_TMUX=false
MODE="build"  # "build" (default) or "plan" (stops after analyst)

# Multi-run evaluation
BASELINE_RUNS="${RALPH_BASELINE_RUNS:-2}"     # baseline evidence
EVAL_RUNS="${RALPH_EVAL_RUNS:-3}"             # first/final evidence
PASSES_REQUIRED="${RALPH_PASSES_REQUIRED:-0}" # 0 = majority rule; otherwise fixed threshold

# Progress scoring weights (tune as you learn)
W_STAGE="${RALPH_W_STAGE:-100}"
W_ERROR="${RALPH_W_ERROR:-2}"
W_NETFAIL="${RALPH_W_NETFAIL:-6}"
W_TIMEOUT="${RALPH_W_TIMEOUT:-60}"
W_MISSINGLOG="${RALPH_W_MISSINGLOG:-3}"

# Decision guardrails
CONSECUTIVE_REVERT_LIMIT="${CONSECUTIVE_REVERT_LIMIT:-5}"
MIN_PROGRESS_DELTA="${RALPH_MIN_PROGRESS_DELTA:-15}"   # score delta threshold for PROGRESS vs NO_CHANGE
ALLOW_KEEP_ON_FLAKE_PROGRESS="${RALPH_ALLOW_KEEP_ON_FLAKE_PROGRESS:-false}"

# URLs (override via env)
FRONTEND_URL="${RALPH_FRONTEND_URL:-https://michaelglendinning.com}"
BACKEND_URL="${RALPH_BACKEND_URL:-}"
GPU_URL="${RALPH_GPU_URL:-}"

PROJECT_ROOT="$(pwd)"
RALPH_DIR="$PROJECT_ROOT/.ralph"
LOG_FILE="$RALPH_DIR/iteration-log.md"
STATE_FILE="$RALPH_DIR/current-state.json"

BASELINE_DIR="$RALPH_DIR/baseline"
WORK_ROOT="$RALPH_DIR/work"
EVAL_ROOT="$RALPH_DIR/evals"
SCHEMA_DIR="$RALPH_DIR/schemas"

SHARED_NODE_MODULES="$PROJECT_ROOT/node_modules"

RSYNC_EXCLUDES=(
  "--exclude=.ralph/"
  "--exclude=.git/"
  "--exclude=node_modules/"
  "--exclude=dist/"
  "--exclude=build/"
  "--exclude=coverage/"
  "--exclude=playwright-report/"
  "--exclude=test-results/"
  "--exclude=.playwright/"
  "--exclude=.next/"
  "--exclude=target/"
  "--exclude=out/"
  "--exclude=.angular/"
  "--exclude=__pycache__/"
  "--exclude=*.pyc"
)

# Agent names (.claude/agents/{name}.md)
ANALYST_AGENT="${ANALYST_AGENT:-analyst-ralph}"
IMPLEMENTER_AGENT="${IMPLEMENTER_AGENT:-implementer-ralph}"
REVIEWER_AGENT="${REVIEWER_AGENT:-reviewer-ralph}"
GESTALT_AGENT="${GESTALT_AGENT:-gestalt-ralph}"
SECURITY_AGENT="${SECURITY_AGENT:-security-ralph}"
# Models (override if you want)
ANALYST_MODEL="${ANALYST_MODEL:-opus}"
IMPLEMENTER_MODEL="${IMPLEMENTER_MODEL:-sonnet}"
REVIEWER_MODEL="${REVIEWER_MODEL:-opus}"
EXTRACTOR_MODEL="${EXTRACTOR_MODEL:-haiku}"
GESTALT_MODEL="${GESTALT_MODEL:-haiku}"
SECURITY_MODEL="${SECURITY_MODEL:-haiku}"

# Loop ID (3 chars)
LOOP_ID="$(head -c 100 /dev/urandom | tr -dc 'a-z0-9' | head -c 3)"

CONSECUTIVE_REVERTS=0

# ──────────────────────────────────────────────────────────────────────────────
# ARGUMENT PARSING
# ──────────────────────────────────────────────────────────────────────────────

show_help() {
  cat <<'EOF'
maze-ralph.sh (v3.4) - No-git transactional Ralph loop with flake-aware evaluation

USAGE:
  ./maze-ralph.sh [MODE] [OPTIONS]

MODES:
  (default)            Full build mode - run complete loop
  plan                 Plan mode - run preflight + baseline + analyst, then stop
                       Outputs plan to .ralph/IMPLEMENTATION_PLAN.md

OPTIONS:
  --max-iterations N   Max iterations (default: 30)
  --headed             Run E2E with visible browser
  --visual             Enable Stage 7 AI visual verification (requires GEMINI_API_KEY)
  --tmux               Run with tmux monitoring panes
  --help, -h           Show help

ENV VARS (common):
  RALPH_FRONTEND_URL=https://michaelglendinning.com
  RALPH_BACKEND_URL=<backend base url>   (optional)
  RALPH_GPU_URL=<gpu base url>           (optional)
  GEMINI_API_KEY=<key>                   (required for --visual)

  RALPH_BASELINE_RUNS=2
  RALPH_EVAL_RUNS=3
  RALPH_PASSES_REQUIRED=0   # 0=majority rule
  RALPH_MIN_PROGRESS_DELTA=15

  RALPH_VERBOSITY=1          # 0=quiet, 1=normal (default), 2=verbose

EXAMPLES:
  ./maze-ralph.sh                        # Run full loop
  ./maze-ralph.sh plan                   # Generate plan only (no implementation)
  ./maze-ralph.sh --max-iterations 5     # Run with iteration limit
  RALPH_VERBOSITY=2 ./maze-ralph.sh      # Run with verbose output
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    plan) MODE="plan"; shift ;;
    --max-iterations) MAX_ITERATIONS="$2"; shift 2 ;;
    --headed) HEADED_FLAG="--headed"; shift ;;
    --visual) VISUAL_FLAG="--visual"; shift ;;
    --tmux) USE_TMUX=true; shift ;;
    --help|-h) show_help; exit 0 ;;
    *) echo "Unknown option: $1"; echo "Use --help"; exit 1 ;;
  esac
done

# ──────────────────────────────────────────────────────────────────────────────
# TMUX LAUNCHER
# ──────────────────────────────────────────────────────────────────────────────

if [[ "$USE_TMUX" == true ]]; then
  if [[ -n "${TMUX:-}" ]]; then
    echo "Error: Already inside tmux."
    exit 1
  fi
  if ! command -v tmux &>/dev/null; then
    echo "Error: tmux not found."
    exit 1
  fi

  SESSION_NAME="ralph-$LOOP_ID"
  SCRIPT_PATH="$(realpath "$0" 2>/dev/null || echo "$0")"
  tmux new-session -d -s "$SESSION_NAME" -n "main" "$SCRIPT_PATH ${HEADED_FLAG:+--headed} ${VISUAL_FLAG:+--visual} --max-iterations $MAX_ITERATIONS"
  tmux split-window -h -t "$SESSION_NAME" "watch -n 1 'tail -n 80 .ralph/current-state.json 2>/dev/null || echo no state yet'"
  tmux split-window -v -t "$SESSION_NAME:0.1" "watch -n 1 'tail -n 120 .ralph/iteration-log.md 2>/dev/null || echo no log yet'"
  tmux select-pane -t "$SESSION_NAME:0.0"
  tmux attach -t "$SESSION_NAME"
  exit 0
fi

# ──────────────────────────────────────────────────────────────────────────────
# LOGGING / STATE - Clean, scannable console output
# ──────────────────────────────────────────────────────────────────────────────

# Colors
C_RESET="\033[0m"
C_DIM="\033[2m"
C_BOLD="\033[1m"
C_RED="\033[0;31m"
C_GREEN="\033[0;32m"
C_YELLOW="\033[0;33m"
C_BLUE="\033[0;34m"
C_MAGENTA="\033[0;35m"
C_CYAN="\033[0;36m"
C_WHITE="\033[0;37m"
C_BG_GREEN="\033[42m"
C_BG_RED="\033[41m"
C_BG_YELLOW="\033[43m"
C_BG_BLUE="\033[44m"

# Verbosity: 0=quiet, 1=normal, 2=verbose
VERBOSITY="${RALPH_VERBOSITY:-1}"

# Core logging (always shown)
log_status()   { echo -e "${C_DIM}│${C_RESET} $1"; }
log_success()  { echo -e "${C_GREEN}✓${C_RESET} $1"; }
log_warning()  { echo -e "${C_YELLOW}!${C_RESET} $1"; }
log_error()    { echo -e "${C_RED}✗${C_RESET} $1"; }

# Verbose logging (only if VERBOSITY >= 2)
log_debug()    { [[ "$VERBOSITY" -ge 2 ]] && echo -e "${C_DIM}  $1${C_RESET}"; }

# Section headers
log_header() {
  local title="$1"
  echo ""
  echo -e "${C_BOLD}${C_BLUE}▓▓▓ ${title} ▓▓▓${C_RESET}"
}

log_section() {
  local title="$1"
  echo -e "${C_DIM}───${C_RESET} ${C_CYAN}${title}${C_RESET}"
}

# Big decision banners
log_decision_keep() {
  echo ""
  echo -e "${C_BG_GREEN}${C_BOLD}                    KEEP                    ${C_RESET}"
  echo ""
}

log_decision_revert() {
  echo ""
  echo -e "${C_BG_RED}${C_BOLD}                   REVERT                   ${C_RESET}"
  echo ""
}

log_decision_fixed() {
  echo ""
  echo -e "${C_BG_GREEN}${C_BOLD}                   FIXED!                   ${C_RESET}"
  echo ""
}

# Progress spinner (for long operations)
SPINNER_PID=""
start_spinner() {
  local msg="$1"
  if [[ "$VERBOSITY" -ge 1 ]]; then
    (
      local spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
      local i=0
      while true; do
        printf "\r${C_DIM}%s${C_RESET} %s" "${spin:i++%${#spin}:1}" "$msg"
        sleep 0.1
      done
    ) &
    SPINNER_PID=$!
    disown
  fi
}

stop_spinner() {
  local result="${1:-done}"
  if [[ -n "$SPINNER_PID" ]]; then
    kill "$SPINNER_PID" 2>/dev/null || true
    wait "$SPINNER_PID" 2>/dev/null || true
    SPINNER_PID=""
    printf "\r\033[K"  # Clear line
  fi
  [[ -n "$result" ]] && log_status "$result"
}

# Compact key-value display
log_kv() {
  local key="$1"
  local val="$2"
  printf "${C_DIM}%s:${C_RESET} %s  " "$key" "$val"
}

# Human notification (audio alert)
notify_human() {
  echo -e '\a'                    # Terminal bell
  tput bel 2>/dev/null || true    # Alternative bell
  # Linux system sound (non-blocking)
  paplay /usr/share/sounds/freedesktop/stereo/bell.oga 2>/dev/null &
}

# E2E result summary (single line)
log_e2e_summary() {
  local label="$1"
  local pass="$2"
  local total="$3"
  local stage="$4"
  local score="$5"
  local flake="$6"

  local pass_color="$C_RED"
  [[ "$pass" == "$total" ]] && pass_color="$C_GREEN"
  [[ "$pass" -gt 0 && "$pass" -lt "$total" ]] && pass_color="$C_YELLOW"

  local flake_indicator=""
  [[ "$flake" == "true" ]] && flake_indicator=" ${C_YELLOW}⚡flaky${C_RESET}"

  echo -e "${C_DIM}│${C_RESET} ${label}: ${pass_color}${pass}/${total}${C_RESET} pass  stage=${stage}  score=${score}${flake_indicator}"
}

# Iteration header (compact)
log_iteration_header() {
  local iter="$1"
  local max="$2"
  local loop_id="$3"

  echo ""
  echo -e "${C_BOLD}╔═══════════════════════════════════════════════════════════════════════════════╗${C_RESET}"
  printf "${C_BOLD}║${C_RESET}  ${C_CYAN}ITERATION %d/%d${C_RESET}                                                    ${C_DIM}[%s]${C_RESET}  ${C_BOLD}║${C_RESET}\n" "$iter" "$max" "$loop_id"
  echo -e "${C_BOLD}╚═══════════════════════════════════════════════════════════════════════════════╝${C_RESET}"
}

# Compact metrics comparison
log_metrics_compare() {
  local before_stage="$1"
  local before_score="$2"
  local after_stage="$3"
  local after_score="$4"

  local stage_arrow="→"
  local score_arrow="→"
  local stage_color="$C_WHITE"
  local score_color="$C_WHITE"

  if [[ "$after_stage" != "null" && "$before_stage" != "null" ]]; then
    if [[ "$after_stage" -gt "$before_stage" ]]; then
      stage_arrow="↑"; stage_color="$C_GREEN"
    elif [[ "$after_stage" -lt "$before_stage" ]]; then
      stage_arrow="↓"; stage_color="$C_RED"
    fi
  fi

  local before_score_int="${before_score%.*}"
  local after_score_int="${after_score%.*}"
  if [[ "$after_score_int" -gt "$before_score_int" ]]; then
    score_arrow="↑"; score_color="$C_GREEN"
  elif [[ "$after_score_int" -lt "$before_score_int" ]]; then
    score_arrow="↓"; score_color="$C_RED"
  fi

  echo -e "${C_DIM}│${C_RESET} Stage: ${before_stage} ${stage_color}${stage_arrow}${C_RESET} ${after_stage}    Score: ${before_score} ${score_color}${score_arrow}${C_RESET} ${after_score}"
}

check_stop_signal() {
  if [[ -f "$RALPH_DIR/STOP" ]]; then
    log_warning "Stop signal detected (.ralph/STOP). Exiting."
    exit 0
  fi
}

# Human visual review (v3.4 - human-in-the-loop verification)
HUMAN_VISUAL_DESCRIPTION=""

prompt_human_visual_review() {
  local screenshot="${1:-/tmp/e2e-maze-screenshot.png}"
  HUMAN_VISUAL_DESCRIPTION=""

  [[ ! -f "$screenshot" ]] && return 1

  notify_human

  # Auto-open screenshot
  xdg-open "$screenshot" 2>/dev/null &

  # Simple prompt - just describe what you see
  echo ""
  echo "┌─────────────────────────────────────────────────────────────┐"
  echo "│  HUMAN VISUAL REVIEW                                        │"
  echo "└─────────────────────────────────────────────────────────────┘"
  echo ""
  echo "  Screenshot: $screenshot (opening...)"
  echo ""
  echo "  Describe what you see (press Enter when done):"
  echo ""
  read -r -p "  > " HUMAN_VISUAL_DESCRIPTION
}

update_state() {
  local phase="$1"
  local status="$2"
  local extra="${3:-null}"

  mkdir -p "$RALPH_DIR"
  cat > "$STATE_FILE" <<EOF
{
  "loop_id": "$LOOP_ID",
  "iteration": ${CURRENT_ITERATION:-0},
  "phase": "$phase",
  "status": "$status",
  "time": "$(date -Iseconds)",
  "extra": $extra
}
EOF
}

# ──────────────────────────────────────────────────────────────────────────────
# UTIL
# ──────────────────────────────────────────────────────────────────────────────

rsync_mirror() {
  local src="$1"
  local dst="$2"
  shift 2
  rsync -a --delete "${RSYNC_EXCLUDES[@]}" "$@" "$src/" "$dst/"
}

ensure_shared_deps() {
  local target_dir="$1"
  if [[ -d "$SHARED_NODE_MODULES" && ! -e "$target_dir/node_modules" ]]; then
    ln -s "$SHARED_NODE_MODULES" "$target_dir/node_modules"
  fi
}

# ──────────────────────────────────────────────────────────────────────────────
# CONTEXT PREAMBLE (compressed - only essential sections)
# ──────────────────────────────────────────────────────────────────────────────

# Load compressed context from CLAUDE.md (only Architecture + Key Notes)
load_context_preamble() {
  local claude_md_file="$PROJECT_ROOT/CLAUDE.md"
  local preamble=""

  if [[ -f "$claude_md_file" ]]; then
    # Extract only essential sections to reduce token overhead
    preamble="## Project Context (compressed)

**Stack**: FastAPI backend + Rust extension, Angular frontend + Three.js/WebGPU
**Backend URL**: Cloud Run (never local)
**E2E Flow**: WebSocket maze-solver -> solution -> GPU render -> visualization

$(sed -n '/^## Architecture/,/^## Development Commands/p' "$claude_md_file" | head -40)

---

"
  else
    preamble="## Project Context
(CLAUDE.md not found)

---

"
  fi

  echo "$preamble"
}

CONTEXT_PREAMBLE=""  # Populated at startup

# ──────────────────────────────────────────────────────────────────────────────
# CROSS-ITERATION MEMORY (markdown-based, token-efficient)
# ──────────────────────────────────────────────────────────────────────────────

MEMORY_FILE="$RALPH_DIR/memory.md"

init_memory() {
  if [[ ! -f "$MEMORY_FILE" ]]; then
    cat > "$MEMORY_FILE" <<'MEMORY'
# Ralph Loop Memory

## Current State
- Stage: unknown
- Failure Point: unknown
- Best Score: 0
- Consecutive Reverts: 0

## Tested Hypotheses

## Working Fixes (KEPT)

## Failed Approaches (REVERTED)

## Key Discoveries

## Do NOT Retry
MEMORY
  fi
}

update_memory_state() {
  local stage="$1"
  local failure_point="$2"
  local score="$3"
  local reverts="$4"

  sed -i "s/^- Stage:.*/- Stage: $stage/" "$MEMORY_FILE"
  sed -i "s/^- Failure Point:.*/- Failure Point: $failure_point/" "$MEMORY_FILE"
  sed -i "s/^- Best Score:.*/- Best Score: $score/" "$MEMORY_FILE"
  sed -i "s/^- Consecutive Reverts:.*/- Consecutive Reverts: $reverts/" "$MEMORY_FILE"
}

add_memory_hypothesis() {
  local status="$1"  # REJECTED, PARTIAL, UNTESTED
  local hypothesis="$2"
  local reason="${3:-}"

  local marker="[ ]"
  [[ "$status" == "REJECTED" ]] && marker="[x]"
  [[ "$status" == "PARTIAL" ]] && marker="[~]"

  local entry="- $marker $status: $hypothesis"
  [[ -n "$reason" ]] && entry="$entry | $reason"

  # Add under "## Tested Hypotheses"
  sed -i "/^## Tested Hypotheses/a\\
$entry" "$MEMORY_FILE"
}

add_memory_kept() {
  local iter="$1"
  local description="$2"
  sed -i "/^## Working Fixes (KEPT)/a\\
- iter $iter: $description" "$MEMORY_FILE"
}

add_memory_reverted() {
  local iter="$1"
  local description="$2"
  local reason="$3"
  sed -i "/^## Failed Approaches (REVERTED)/a\\
- iter $iter: $description | $reason" "$MEMORY_FILE"
}

add_memory_discovery() {
  local discovery="$1"
  sed -i "/^## Key Discoveries/a\\
- $discovery" "$MEMORY_FILE"
}

add_memory_do_not_retry() {
  local approach="$1"
  sed -i "/^## Do NOT Retry/a\\
- $approach" "$MEMORY_FILE"
}

get_memory_context() {
  # Return memory file content for agent context (already compact markdown)
  cat "$MEMORY_FILE" 2>/dev/null || echo "(no memory)"
}

# ──────────────────────────────────────────────────────────────────────────────
# FAILURE FEEDBACK (v3.3 - targeted guidance for next iteration)
#
# Lifecycle distinction (by design):
#   - feedback files: Ephemeral, cleared on KEEP (session-scoped, detailed guidance)
#   - memory.md: Persistent across KEEPs (cross-session, compact rejection list)
#
# Feedback provides rich context for immediate next iterations.
# Memory provides compact "do not retry" list that survives baseline changes.
# ──────────────────────────────────────────────────────────────────────────────

FAILURE_FEEDBACK_DIR="$RALPH_DIR/failure-feedback"

init_failure_feedback() {
  mkdir -p "$FAILURE_FEEDBACK_DIR"
}

write_failure_feedback() {
  local iter="$1"
  local stage="$2"
  local failure_point="$3"
  local assessment="$4"
  local score="$5"
  local baseline_score="$6"
  local flake_class="$7"
  local hypothesis="$8"
  local rationale="$9"
  local files_modified="${10}"
  local human_description="${11:-}"

  local feedback_file="$FAILURE_FEEDBACK_DIR/feedback-$iter.md"

  # Extract error signature from the results file
  local error_sig=""
  if [[ -f "$RALPH_DIR/results-final-$iter.json" ]]; then
    error_sig="$(jq -r '(.console.error_messages // [])[0:3] | join("\n")' "$RALPH_DIR/results-final-$iter.json" 2>/dev/null || echo "unknown")"
  fi

  cat > "$feedback_file" <<FEEDBACK
# Iteration $iter Feedback

## What Failed
- **Stage**: $stage
- **Failure Point**: $failure_point
- **Assessment**: $assessment
- **Score**: $score (baseline: $baseline_score)
- **Flake Class**: $flake_class

## Error Signature
\`\`\`
$error_sig
\`\`\`

## Analyst Hypothesis
$hypothesis

## Why This Iteration Was Reverted
$rationale

## Specific Guidance for Next Iteration
- DO NOT: Retry the same approach with minor tweaks
- DO NOT: Increase timeouts if this was not a timeout failure
- INVESTIGATE: Different root cause hypothesis
- HYPOTHESIS REJECTED: $(echo "$hypothesis" | head -c 200)

## Files Modified (Reverted)
\`\`\`
$files_modified
\`\`\`
FEEDBACK

  # Append human review section if provided (v3.4 - human-in-the-loop)
  if [[ -n "$human_description" ]]; then
    cat >> "$feedback_file" <<HUMAN

## Human Visual Review
**What the human saw:** $human_description

**Screenshot:** /tmp/e2e-maze-screenshot.png
HUMAN
  fi

  log_debug "Failure feedback written to $feedback_file"
}

get_recent_failure_feedback() {
  # Returns up to last 3 failure feedback files (most recent first)
  # This preserves feedback chain across KEEP boundaries
  local current_iter="$1"
  local feedback_found=false

  for offset in 1 2 3; do
    local check_iter=$((current_iter - offset))
    [[ "$check_iter" -lt 1 ]] && continue
    local feedback_file="$FAILURE_FEEDBACK_DIR/feedback-$check_iter.md"
    if [[ -f "$feedback_file" ]]; then
      feedback_found=true
      echo "### Feedback from iteration $check_iter"
      cat "$feedback_file"
      echo ""
    fi
  done

  if [[ "$feedback_found" == "false" ]]; then
    echo "(no previous feedback)"
  fi
}

# Alias for backward compatibility
get_previous_failure_feedback() {
  get_recent_failure_feedback "$1"
}

clear_failure_feedback() {
  # Called after KEEP - clear old feedback files (ephemeral, session-scoped)
  # Memory.md retains rejection list across KEEPs (persistent, cross-session)
  rm -f "$FAILURE_FEEDBACK_DIR"/feedback-*.md 2>/dev/null || true
  log_debug "Cleared failure feedback files"
}

# ──────────────────────────────────────────────────────────────────────────────
# SCHEMAS (persisted for transparency + reuse)
# ──────────────────────────────────────────────────────────────────────────────

write_schemas() {
  mkdir -p "$SCHEMA_DIR"

  cat > "$SCHEMA_DIR/analyst.schema.json" <<'JSON'
{
  "type":"object",
  "additionalProperties":false,
  "properties":{
    "summary":{"type":"string"},
    "likely_stage":{"type":["integer","null"],"minimum":1,"maximum":6},
    "hypotheses":{"type":"array","items":{"type":"string"}},
    "files_to_inspect":{"type":"array","items":{"type":"string"}},
    "files_to_modify":{"type":"array","items":{"type":"string"}},
    "plan_steps":{"type":"array","items":{
      "type":"object","additionalProperties":false,
      "properties":{"step":{"type":"string"},"rationale":{"type":"string"},"expected_signal":{"type":"string"}},
      "required":["step","rationale","expected_signal"]
    }},
    "commands":{"type":"array","items":{"type":"string"}},
    "risk_notes":{"type":"array","items":{"type":"string"}}
  },
  "required":["summary","files_to_modify","plan_steps"]
}
JSON

  cat > "$SCHEMA_DIR/implementer.schema.json" <<'JSON'
{
  "type":"object",
  "additionalProperties":false,
  "properties":{
    "modified_files":{"type":"array","items":{"type":"string"}},
    "changes":{"type":"array","items":{
      "type":"object","additionalProperties":false,
      "properties":{"file":{"type":"string"},"description":{"type":"string"}},
      "required":["file","description"]
    }},
    "commands_run":{"type":"array","items":{"type":"string"}},
    "notes":{"type":"string"}
  },
  "required":["modified_files","changes"]
}
JSON

  cat > "$SCHEMA_DIR/reviewer.schema.json" <<'JSON'
{
  "type":"object",
  "additionalProperties":false,
  "properties":{
    "assessment":{"type":"string","enum":["FIXED","PROGRESS","NO_CHANGE","REGRESSION"]},
    "decision":{"type":"string","enum":["KEEP","REVERT"]},
    "refinement_used":{"type":"integer","minimum":0,"maximum":3},
    "rationale":{"type":"string"},
    "refinement_actions":{"type":"array","items":{"type":"string"}},
    "iteration_log":{"type":"string"},
    "before":{"type":"object","additionalProperties":false,
      "properties":{
        "pass_rate":{"type":"number","minimum":0,"maximum":1},
        "success":{"type":"boolean"},
        "stage_number":{"type":["integer","null"],"minimum":1,"maximum":6},
        "failure_point":{"type":"string"},
        "errors":{"type":"integer","minimum":0},
        "best_score":{"type":"number"}
      },
      "required":["pass_rate","success","stage_number","failure_point","errors","best_score"]
    },
    "after":{"type":"object","additionalProperties":false,
      "properties":{
        "pass_rate":{"type":"number","minimum":0,"maximum":1},
        "success":{"type":"boolean"},
        "stage_number":{"type":["integer","null"],"minimum":1,"maximum":6},
        "failure_point":{"type":"string"},
        "errors":{"type":"integer","minimum":0},
        "best_score":{"type":"number"},
        "flake":{"type":"boolean"},
        "flake_class":{"type":"string"}
      },
      "required":["pass_rate","success","stage_number","failure_point","errors","best_score","flake","flake_class"]
    }
  },
  "required":["assessment","decision","rationale","iteration_log","before","after","refinement_used","refinement_actions"]
}
JSON
}

schema_text() {
  local file="$1"
  cat "$file"
}

# ──────────────────────────────────────────────────────────────────────────────
# SANDBOX TRANSACTIONS (NO git)
# ──────────────────────────────────────────────────────────────────────────────

init_baseline() {
  mkdir -p "$RALPH_DIR" "$WORK_ROOT" "$EVAL_ROOT"
  if [[ ! -d "$BASELINE_DIR" ]]; then
    log_debug "Creating baseline snapshot"
    mkdir -p "$BASELINE_DIR"
    rsync_mirror "$PROJECT_ROOT" "$BASELINE_DIR"
    ensure_shared_deps "$BASELINE_DIR"
  else
    ensure_shared_deps "$BASELINE_DIR"
  fi
}

create_workdir() {
  local iter="$1"
  local workdir="$WORK_ROOT/${LOOP_ID}-${iter}"
  rm -rf "$workdir" 2>/dev/null || true
  mkdir -p "$workdir"

  # Fast clone via hardlinks (same filesystem) → fallback to rsync
  if cp -al "$BASELINE_DIR/." "$workdir/" 2>/dev/null; then
    :
  else
    rsync_mirror "$BASELINE_DIR" "$workdir"
  fi

  ensure_shared_deps "$workdir"
  echo "$workdir"
}

discard_workdir() {
  local workdir="$1"
  rm -rf "$workdir" 2>/dev/null || true
}

promote_workdir_to_baseline() {
  local workdir="$1"
  rsync_mirror "$workdir" "$BASELINE_DIR"
  ensure_shared_deps "$BASELINE_DIR"
}

apply_baseline_to_project_root() {
  log_debug "Syncing baseline to project root"
  rsync_mirror "$BASELINE_DIR" "$PROJECT_ROOT"
}

compute_modified_files() {
  local workdir="$1"
  local outfile="$2"
  rsync -ani --delete "${RSYNC_EXCLUDES[@]}" "$BASELINE_DIR/" "$workdir/" \
    | awk '{print $2}' | sed -E 's#/$##' | grep -vE '^\s*$' | sort -u > "$outfile" || true
}

# ──────────────────────────────────────────────────────────────────────────────
# PHASE 0: PREFLIGHT (environment health)
# ──────────────────────────────────────────────────────────────────────────────

discover_urls_from_preflight_script() {
  local script="$PROJECT_ROOT/run-e2e-preflight.sh"
  [[ -f "$script" ]] || return 0

  if [[ -z "$BACKEND_URL" ]]; then
    BACKEND_URL="$(grep -E '^CLOUD_RUN_URL=' "$script" | head -n1 | sed -E 's/^CLOUD_RUN_URL=\"?([^\"\n]+)\"?.*/\1/' || true)"
  fi
  if [[ -z "$GPU_URL" ]]; then
    GPU_URL="$(grep -E '^GCE_GPU_URL=' "$script" | head -n1 | sed -E 's/^GCE_GPU_URL=\"?([^\"\n]+)\"?.*/\1/' || true)"
  fi
}

curl_health() {
  local url="$1"
  local timeout="${2:-8}"
  curl -sS -k --connect-timeout "$timeout" "$url" 2>/dev/null || true
}

run_preflight() {
  discover_urls_from_preflight_script

  local frontend="$FRONTEND_URL"
  local backend="$BACKEND_URL"
  local gpu="$GPU_URL"

  local status="OK"
  local details="{}"

  local fe_ok=false
  local be_ok=false
  local gpu_ok=false

  log_section "Preflight"
  update_state "preflight" "running"

  # Frontend reachability (required)
  if curl_health "$frontend" 5 >/dev/null; then
    fe_ok=true
    log_kv "Frontend" "✓"
  else
    fe_ok=false
    status="DOWN"
    log_kv "Frontend" "✗ DOWN"
  fi

  # Backend health (optional)
  if [[ -n "$backend" ]]; then
    local resp
    resp="$(curl_health "${backend%/}/health" 10)"
    if echo "$resp" | grep -qiE 'healthy|ok|running'; then
      be_ok=true
      log_kv "Backend" "✓"
    else
      be_ok=false
      [[ "$status" == "OK" ]] && status="DEGRADED"
      log_kv "Backend" "?"
    fi
  else
    log_kv "Backend" "—"
  fi

  # GPU health (optional)
  if [[ -n "$gpu" ]]; then
    local resp
    resp="$(curl_health "${gpu%/}/health" 12)"
    if echo "$resp" | grep -qiE 'healthy|ok|running'; then
      gpu_ok=true
      log_kv "GPU" "✓"
    else
      gpu_ok=false
      [[ "$status" == "OK" ]] && status="DEGRADED"
      log_kv "GPU" "?"
    fi
  else
    log_kv "GPU" "—"
  fi
  echo ""  # End the key-value line

  mkdir -p "$RALPH_DIR"
  cat > "$RALPH_DIR/preflight.json" <<EOF
{
  "timestamp": "$(date -Iseconds)",
  "status": "$status",
  "frontend_url": "$frontend",
  "backend_url": "${backend:-null}",
  "gpu_url": "${gpu:-null}",
  "checks": {
    "frontend_reachable": $fe_ok,
    "backend_healthy": $be_ok,
    "gpu_healthy": $gpu_ok
  }
}
EOF

  update_state "preflight" "complete" "$(cat "$RALPH_DIR/preflight.json")"

  if [[ "$status" == "DOWN" ]]; then
    log_error "Preflight status DOWN. Fix environment first, then rerun."
    echo "## Preflight: DOWN" >> "$LOG_FILE"
    echo "" >> "$LOG_FILE"
    echo "\`\`\`json" >> "$LOG_FILE"
    cat "$RALPH_DIR/preflight.json" >> "$LOG_FILE"
    echo "" >> "$LOG_FILE"
    echo "\`\`\`" >> "$LOG_FILE"
    exit 2
  fi

  if [[ "$status" == "DEGRADED" ]]; then
    log_warning "Preflight DEGRADED. Loop will continue, but failures may be environmental."
  fi
}

# ──────────────────────────────────────────────────────────────────────────────
# E2E EVALUATION (single run + multi-run aggregation)
# ──────────────────────────────────────────────────────────────────────────────

ensure_result_file() {
  local out="$1"
  if [[ ! -f "$out" ]]; then
    cat > "$out" <<EOF
{
  "success": false,
  "timestamp": "$(date -Iseconds)",
  "failure_point": "NO_RESULTS_FILE",
  "failure_stage_number": null,
  "console": { "errors": 999, "error_messages": ["NO_RESULTS_FILE"] },
  "network": { "failed": 999, "total": 0, "requests": [] },
  "expected_logs": { "missing": [], "found": [] },
  "summary": "FAILURE: NO_RESULTS_FILE"
}
EOF
  fi
}

score_run_json() {
  local file="$1"
  jq --argjson W_STAGE "$W_STAGE" \
     --argjson W_ERROR "$W_ERROR" \
     --argjson W_NETFAIL "$W_NETFAIL" \
     --argjson W_TIMEOUT "$W_TIMEOUT" \
     --argjson W_MISSINGLOG "$W_MISSINGLOG" \
     '
     def has_timeout:
       ((.console.error_messages // []) | join(" ") | test("timeout|timed out|Timeout"; "i"))
       or ((.summary // "") | test("timeout|timed out|Timeout"; "i"));
     def missing_count: ((.expected_logs.missing // []) | length);
     def stage_num: (.failure_stage_number // 0);

     if .success == true then
       1000
     else
       (stage_num * $W_STAGE)
       - ((.console.errors // 0) * $W_ERROR)
       - ((.network.failed // 0) * $W_NETFAIL)
       - (missing_count * $W_MISSINGLOG)
       - (if has_timeout then $W_TIMEOUT else 0 end)
     end
     ' "$file"
}

signature_run_json() {
  local file="$1"
  jq -r '
    if .success == true then
      "PASS"
    else
      (
        "S" + ((.failure_stage_number // 0) | tostring) + "|" +
        ((.failure_point // "unknown") | tostring) + "|" +
        (((.console.error_messages // [])[0] // "") | tostring | gsub("\\s+";" ") | .[0:120])
      )
    end
  ' "$file"
}

summarize_eval_dir() {
  local eval_dir="$1"
  local out_summary="$2"

  # Build runs array with derived fields
  jq -n --arg dir "$eval_dir" '
    def files: ( [inputs] | map(select(. != null)) );
    {}' >/dev/null

  # shell collects run files
  local run_files=()
  while IFS= read -r f; do run_files+=("$f"); done < <(ls -1 "$eval_dir"/run-*.json 2>/dev/null | sort -V || true)

  local tmp_runs="$eval_dir/_runs.tmp.jsonl"
  : > "$tmp_runs"

  for f in "${run_files[@]}"; do
    local score sig
    score="$(score_run_json "$f")"
    sig="$(signature_run_json "$f")"
    jq --arg sig "$sig" --argjson score "$score" '
      {
        file: input_filename,
        success: (.success // false),
        stage_number: (.failure_stage_number // null),
        failure_point: (.failure_point // "unknown"),
        errors: (.console.errors // 0),
        network_failed: (.network.failed // 0),
        missing_expected_logs: ((.expected_logs.missing // []) | length),
        signature: $sig,
        score: $score,
        timeout_like: (
          ((.console.error_messages // []) | join(" ") | test("timeout|timed out|Timeout"; "i"))
          or ((.summary // "") | test("timeout|timed out|Timeout"; "i"))
        ),
        network_like: (
          (.network.failed // 0) > 0
          or ((.console.error_messages // []) | join(" ") | test("net::ERR|ECONN|ENOTFOUND|EAI_AGAIN"; "i"))
        )
      }
    ' "$f" >> "$tmp_runs"
  done

  # Aggregate
  jq -s '
    def avg(x): (if (x|length)==0 then 0 else (x|add)/(x|length) end);
    def bool_any(x): (x|map(select(.==true))|length) > 0;

    . as $runs
    | ($runs | map(select(.success==true)) | length) as $pass
    | ($runs | length) as $total
    | ($total - $pass) as $fail
    | ($runs | map(.score) | max // 0) as $best_score
    | ($runs | map(.score) | avg(.)) as $avg_score
    | ($runs | map(.signature) | unique) as $uniq_sigs
    | ($uniq_sigs | length) as $uniq_sig_count
    | ($runs | map(.timeout_like) | bool_any(.)) as $any_timeout
    | ($runs | map(.network_like) | bool_any(.)) as $any_network

    | (if $total==0 then 0 else ($pass / $total) end) as $pass_rate

    | (if $pass>0 and $fail>0 then true else false end) as $is_flake

    | (if $is_flake and $any_timeout then "TIMEOUT_FLAKE"
       elif $is_flake and $any_network then "NETWORK_FLAKE"
       elif $is_flake then "PASS_FAIL_FLAKE"
       elif $fail>0 and $uniq_sig_count>1 then "MULTI_FAIL_FLAKE"
       elif $pass==$total then "CONSISTENT_PASS"
       else "CONSISTENT_FAIL"
       end) as $flake_class

    | (
        if $pass>0
        then ($runs | map(select(.success==true)) | sort_by(.score) | last)
        else ($runs | sort_by(.score) | last)
        end
      ) as $rep

    | {
        total_runs: $total,
        pass_count: $pass,
        fail_count: $fail,
        pass_rate: $pass_rate,
        flake: $is_flake,
        flake_class: $flake_class,
        unique_signatures: $uniq_sigs,
        best_score: $best_score,
        avg_score: $avg_score,
        representative: $rep,
        runs: $runs
      }
  ' "$tmp_runs" > "$out_summary"

  rm -f "$tmp_runs" 2>/dev/null || true
}

passes_threshold() {
  local summary="$1"
  local req="$2"
  local pass_count total
  pass_count="$(jq -r '.pass_count' "$summary")"
  total="$(jq -r '.total_runs' "$summary")"

  if [[ "$total" == "0" ]]; then
    echo "false"; return
  fi

  if [[ "$req" != "0" ]]; then
    [[ "$pass_count" -ge "$req" ]] && echo "true" || echo "false"
    return
  fi

  # majority rule
  local need=$(( total / 2 + 1 ))
  [[ "$pass_count" -ge "$need" ]] && echo "true" || echo "false"
}

run_e2e_once() {
  local label="$1"    # label for log
  local workdir="$2"
  local out_file="$3"
  local quiet="${4:-true}"

  local quiet_args=""
  [[ "$quiet" == "true" ]] && quiet_args="--quiet"

  update_state "e2e_${label}" "running"
  ( cd "$workdir" && ./test-e2e.sh $quiet_args $HEADED_FLAG $VISUAL_FLAG ) || true
  ensure_result_file "/tmp/e2e-maze-results.json"
  cp "/tmp/e2e-maze-results.json" "$out_file" 2>/dev/null || true
}

run_e2e_eval() {
  local label="$1"       # baseline | first-<iter> | final-<iter>
  local workdir="$2"
  local runs="$3"

  local eval_dir="$EVAL_ROOT/$label"
  rm -rf "$eval_dir" 2>/dev/null || true
  mkdir -p "$eval_dir"

  log_debug "Running E2E: $label ($runs runs)"

  for i in $(seq 1 "$runs"); do
    run_e2e_once "$label.run$i" "$workdir" "$eval_dir/run-$i.json" "true"
  done

  summarize_eval_dir "$eval_dir" "$eval_dir/summary.json"

  # Print compact summary
  local pass_count total rep_stage rep_point flake_class best_score flake
  pass_count="$(jq -r '.pass_count' "$eval_dir/summary.json" 2>/dev/null || echo 0)"
  total="$(jq -r '.total_runs' "$eval_dir/summary.json" 2>/dev/null || echo 0)"
  rep_stage="$(jq -r '.representative.stage_number // null' "$eval_dir/summary.json" 2>/dev/null || echo null)"
  rep_point="$(jq -r '.representative.failure_point' "$eval_dir/summary.json" 2>/dev/null || echo unknown)"
  flake_class="$(jq -r '.flake_class' "$eval_dir/summary.json" 2>/dev/null || echo CONSISTENT_FAIL)"
  best_score="$(jq -r '.best_score' "$eval_dir/summary.json" 2>/dev/null || echo 0)"
  flake="$(jq -r '.flake' "$eval_dir/summary.json" 2>/dev/null || echo false)"
  log_e2e_summary "$label" "$pass_count" "$total" "$rep_stage" "$best_score" "$flake"

  # Copy representative run to legacy path for compatibility
  local rep_file
  rep_file="$(jq -r '.representative.file' "$eval_dir/summary.json" | sed 's#^.*run-#run-#')"
  if [[ -f "$eval_dir/$rep_file" ]]; then
    cp "$eval_dir/$rep_file" "/tmp/e2e-maze-results.json" 2>/dev/null || true
  fi

  echo "$eval_dir"
}

# Assessment between two summaries
compute_assessment() {
  local before_summary="$1"
  local after_summary="$2"

  local before_pass after_pass
  before_pass="$(passes_threshold "$before_summary" "$PASSES_REQUIRED")"
  after_pass="$(passes_threshold "$after_summary" "$PASSES_REQUIRED")"

  if [[ "$after_pass" == "true" ]]; then
    echo "FIXED"; return
  fi

  local bscore ascore
  bscore="$(jq -r '.best_score' "$before_summary")"
  ascore="$(jq -r '.best_score' "$after_summary")"

  # numeric compare (bash only integers; jq gives numbers; coerce)
  bscore="${bscore%.*}"
  ascore="${ascore%.*}"

  local delta=$(( ascore - bscore ))

  if (( delta >= MIN_PROGRESS_DELTA )); then
    echo "PROGRESS"
  elif (( delta <= -MIN_PROGRESS_DELTA )); then
    echo "REGRESSION"
  else
    echo "NO_CHANGE"
  fi
}

# ──────────────────────────────────────────────────────────────────────────────
# CLAUDE OUTPUT HELPERS
# ──────────────────────────────────────────────────────────────────────────────

write_claude_outputs() {
  local json_in="$1"
  local md_out="$2"
  local structured_out="$3"
  jq -r '.result // ""' "$json_in" > "$md_out" 2>/dev/null || true
  jq '.structured_output' "$json_in" > "$structured_out" 2>/dev/null || true
}

# ──────────────────────────────────────────────────────────────────────────────
# PRE-FLIGHT REQUIREMENTS CHECK
# ──────────────────────────────────────────────────────────────────────────────

mkdir -p "$RALPH_DIR"
touch "$LOG_FILE" 2>/dev/null || true

if ! command -v claude &>/dev/null; then log_error "claude CLI not found"; exit 1; fi
if ! command -v jq &>/dev/null; then log_error "jq not found"; exit 1; fi
if ! command -v rsync &>/dev/null; then log_error "rsync not found"; exit 1; fi
if ! command -v curl &>/dev/null; then log_error "curl not found"; exit 1; fi

write_schemas

# Console startup banner
log_header "Ralph Loop v3.4"
log_kv "Loop ID" "$LOOP_ID"
log_kv "Max Iterations" "$MAX_ITERATIONS"
log_kv "Mode" "$MODE"
echo ""

# Header for markdown log
cat > "$LOG_FILE" <<EOF
# Ralph Loop - Iteration Log (v3.4)

| Property | Value |
|----------|-------|
| **Project** | Maze Solver Animation Pipeline |
| **Loop ID** | \`$LOOP_ID\` |
| **Started** | $(date) |
| **Max Iterations** | $MAX_ITERATIONS |
| **Mode** | $MODE |
| **Transaction Mode** | Sandbox baseline/work (no git) |
| **Baseline Runs** | $BASELINE_RUNS |
| **Eval Runs** | $EVAL_RUNS |
| **Pass Threshold** | $( [[ "$PASSES_REQUIRED" == "0" ]] && echo "majority" || echo "$PASSES_REQUIRED" ) |

---

EOF

# ──────────────────────────────────────────────────────────────────────────────
# STARTUP
# ──────────────────────────────────────────────────────────────────────────────

run_preflight
check_stop_signal
init_baseline
init_memory
init_failure_feedback

# Load context preamble (CLAUDE.md) once for all agents
log_debug "Loading context preamble"
CONTEXT_PREAMBLE="$(load_context_preamble)"

if [[ "$MODE" == "plan" ]]; then
  log_status "Plan mode: will stop after analyst"
fi

# ──────────────────────────────────────────────────────────────────────────────
# BASELINE EVALUATION
# ──────────────────────────────────────────────────────────────────────────────

log_section "Baseline E2E"
CURRENT_ITERATION=0
update_state "baseline" "running"
BASE_EVAL_DIR="$(run_e2e_eval "baseline" "$BASELINE_DIR" "$BASELINE_RUNS")"
cp "$BASE_EVAL_DIR/summary.json" "$RALPH_DIR/baseline-summary.json" 2>/dev/null || true

# Keep legacy result file too
cp "/tmp/e2e-maze-results.json" "$RALPH_DIR/results-baseline.json" 2>/dev/null || true

BASE_PASSES="$(passes_threshold "$BASE_EVAL_DIR/summary.json" "$PASSES_REQUIRED")"
BASE_FLAKE="$(jq -r '.flake' "$BASE_EVAL_DIR/summary.json")"
BASE_REP_STAGE="$(jq -r '.representative.stage_number // null' "$BASE_EVAL_DIR/summary.json")"
BASE_REP_POINT="$(jq -r '.representative.failure_point' "$BASE_EVAL_DIR/summary.json")"
BASE_REP_ERRORS="$(jq -r '.representative.errors' "$BASE_EVAL_DIR/summary.json")"
BASE_BEST_SCORE="$(jq -r '.best_score' "$BASE_EVAL_DIR/summary.json")"

if [[ "$BASE_PASSES" == "true" ]]; then
  log_decision_fixed
  if [[ "$BASE_FLAKE" == "true" ]]; then
    log_warning "Baseline flaky - consider stabilizing"
  fi
  apply_baseline_to_project_root
  update_state "complete" "success" "{\"note\":\"baseline passing\"}"
  exit 0
fi

# Update memory with baseline state
update_memory_state "$BASE_REP_STAGE" "$BASE_REP_POINT" "$BASE_BEST_SCORE" "0"

# ──────────────────────────────────────────────────────────────────────────────
# MAIN LOOP
# ──────────────────────────────────────────────────────────────────────────────

for CURRENT_ITERATION in $(seq 1 "$MAX_ITERATIONS"); do
  log_iteration_header "$CURRENT_ITERATION" "$MAX_ITERATIONS" "$LOOP_ID"

  check_stop_signal
  update_state "iteration_start" "running"

  WORKDIR="$(create_workdir "$CURRENT_ITERATION")"
  MODIFIED_FILES_LIST="$RALPH_DIR/modified-files-$CURRENT_ITERATION.txt"
  : > "$MODIFIED_FILES_LIST"

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 2: Analyst (read-only) → structured plan
  # ────────────────────────────────────────────────────────────────────────────
  log_section "Analyst"
  update_state "analysis" "running"

  ANALYST_OUT_JSON="$RALPH_DIR/analyst-$CURRENT_ITERATION.output.json"
  ANALYST_STRUCT="$RALPH_DIR/analyst-$CURRENT_ITERATION.structured.json"
  ANALYST_MD="$RALPH_DIR/fix-plan-$CURRENT_ITERATION.md"

  ANALYST_CONTEXT_FILE="$RALPH_DIR/analyst-$CURRENT_ITERATION.context.txt"

  # Get recent failure feedback (v3.3 - aggregates up to 3 recent feedback files)
  PREV_FAILURE_FEEDBACK="$(get_recent_failure_feedback "$CURRENT_ITERATION")"

  cat > "$ANALYST_CONTEXT_FILE" <<CONTEXT
${CONTEXT_PREAMBLE}You are diagnosing a failing E2E flow. Iteration $CURRENT_ITERATION of $MAX_ITERATIONS.

## Evidence Files (read these)
- Preflight: $RALPH_DIR/preflight.json
- Baseline summary: $EVAL_ROOT/baseline/summary.json
- Baseline run: $RALPH_DIR/results-baseline.json

## Previous Iteration Feedback (v3.3)
$PREV_FAILURE_FEEDBACK

## Loop Memory (avoid repeating failed approaches)
$(get_memory_context)

## Your Task
Produce a minimal, testable fix plan. Do NOT repeat approaches marked in feedback or memory.
CONTEXT

  if ! ( cd "$WORKDIR" && \
      timeout 300 claude -p \
        --agent "$ANALYST_AGENT" \
        --model "$ANALYST_MODEL" \
        --tools "Read,WebSearch,WebFetch,Bash" \
        --allowedTools "Read,WebSearch,WebFetch,Bash" \
        --output-format json \
        --json-schema "$(schema_text "$SCHEMA_DIR/analyst.schema.json")" \
        "$(cat "$ANALYST_CONTEXT_FILE")" \
      ) > "$ANALYST_OUT_JSON" 2>"$RALPH_DIR/analyst-$CURRENT_ITERATION.stderr.log"
  then
    log_error "Analyst failed"
    discard_workdir "$WORKDIR"
    continue
  fi

  write_claude_outputs "$ANALYST_OUT_JSON" "$ANALYST_MD" "$ANALYST_STRUCT"
  log_success "Plan ready"

  # ────────────────────────────────────────────────────────────────────────────
  # Plan Mode: Write to IMPLEMENTATION_PLAN.md and exit
  # ────────────────────────────────────────────────────────────────────────────
  if [[ "$MODE" == "plan" ]]; then
    log_section "Writing Plan"

    IMPL_PLAN_FILE="$RALPH_DIR/IMPLEMENTATION_PLAN.md"

    # Write structured plan to IMPLEMENTATION_PLAN.md
    {
      echo "# Implementation Plan - Loop $LOOP_ID"
      echo ""
      echo "Generated: $(date)"
      echo ""
      echo "## Current Status"
      echo ""
      echo "- **Baseline Stage**: $BASE_REP_STAGE"
      echo "- **Failure Point**: $BASE_REP_POINT"
      echo "- **Best Score**: $BASE_BEST_SCORE"
      echo "- **Flaky**: $BASE_FLAKE"
      echo ""
      echo "## Analysis Summary"
      echo ""
      jq -r '.summary // "No summary available"' "$ANALYST_STRUCT" 2>/dev/null || echo "No summary available"
      echo ""
      echo "## Hypotheses"
      echo ""
      jq -r '(.hypotheses // [])[] | "- " + .' "$ANALYST_STRUCT" 2>/dev/null || echo "- (none)"
      echo ""
      echo "## Plan Steps"
      echo ""
      jq -r '(.plan_steps // [])[] | "### " + .step + "\n\n**Rationale**: " + .rationale + "\n\n**Expected Signal**: " + .expected_signal + "\n"' "$ANALYST_STRUCT" 2>/dev/null || echo "- (none)"
      echo ""
      echo "## Files to Modify"
      echo ""
      jq -r '(.files_to_modify // [])[] | "- `" + . + "`"' "$ANALYST_STRUCT" 2>/dev/null || echo "- (none)"
      echo ""
      echo "## Commands"
      echo ""
      jq -r '(.commands // [])[] | "```bash\n" + . + "\n```"' "$ANALYST_STRUCT" 2>/dev/null || echo "(none)"
      echo ""
      echo "## Risk Notes"
      echo ""
      jq -r '(.risk_notes // [])[] | "- " + .' "$ANALYST_STRUCT" 2>/dev/null || echo "- (none)"
      echo ""
      echo "---"
      echo ""
      echo "*Plan generated by Ralph loop. Run \`./maze-ralph.sh\` to execute.*"
    } > "$IMPL_PLAN_FILE"

    log_success "Plan written"

    # Clean up workdir
    discard_workdir "$WORKDIR"

    echo ""
    log_header "Plan Ready"
    log_status "Plan: $IMPL_PLAN_FILE"
    log_status "Run './maze-ralph.sh' to execute"
    echo ""

    exit 0
  fi

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 3: Implementer → apply plan
  # ────────────────────────────────────────────────────────────────────────────
  log_section "Implementer"
  update_state "implementation" "running"

  IMPLEMENTER_OUT_JSON="$RALPH_DIR/implementer-$CURRENT_ITERATION.output.json"
  IMPLEMENTER_STRUCT="$RALPH_DIR/implementer-$CURRENT_ITERATION.structured.json"
  IMPLEMENTER_MD="$RALPH_DIR/implementation-$CURRENT_ITERATION.md"

  IMPLEMENTER_CONTEXT_FILE="$RALPH_DIR/implementer-$CURRENT_ITERATION.context.txt"
  cat > "$IMPLEMENTER_CONTEXT_FILE" <<CONTEXT
${CONTEXT_PREAMBLE}Ralph loop $LOOP_ID iteration $CURRENT_ITERATION.

Apply the analyst plan at: $RALPH_DIR/analyst-$CURRENT_ITERATION.structured.json

Constraints:
- Study the project context above before making changes
- Minimal scope. No wide refactors.
- All edits must be in this sandbox (your CWD).
- Use RALPH[$LOOP_ID:$CURRENT_ITERATION] comments on nontrivial changes.

After changes, you may run ./test-e2e.sh once to sanity check, but avoid burning time.
CONTEXT

  if ! ( cd "$WORKDIR" && \
      timeout 300 claude -p \
        --agent "$IMPLEMENTER_AGENT" \
        --model "$IMPLEMENTER_MODEL" \
        --tools "Read,Edit,Write,Bash" \
        --allowedTools "Read,Edit,Write,Bash" \
        --output-format json \
        --json-schema "$(schema_text "$SCHEMA_DIR/implementer.schema.json")" \
        "$(cat "$IMPLEMENTER_CONTEXT_FILE")" \
      ) > "$IMPLEMENTER_OUT_JSON" 2>"$RALPH_DIR/implementer-$CURRENT_ITERATION.stderr.log"
  then
    log_error "Implementer failed"
    discard_workdir "$WORKDIR"
    continue
  fi

  write_claude_outputs "$IMPLEMENTER_OUT_JSON" "$IMPLEMENTER_MD" "$IMPLEMENTER_STRUCT"
  log_success "Changes applied"

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 4: First evaluation (multi-run)
  # ────────────────────────────────────────────────────────────────────────────
  log_section "First E2E"
  update_state "first_check" "running"

  FIRST_LABEL="first-$CURRENT_ITERATION"
  FIRST_EVAL_DIR="$(run_e2e_eval "$FIRST_LABEL" "$WORKDIR" "$EVAL_RUNS")"
  cp "$FIRST_EVAL_DIR/summary.json" "$RALPH_DIR/summary-first-$CURRENT_ITERATION.json" 2>/dev/null || true
  cp "/tmp/e2e-maze-results.json" "$RALPH_DIR/results-first-$CURRENT_ITERATION.json" 2>/dev/null || true

  FIRST_PASSES="$(passes_threshold "$FIRST_EVAL_DIR/summary.json" "$PASSES_REQUIRED")"
  FIRST_FLAKE="$(jq -r '.flake' "$FIRST_EVAL_DIR/summary.json")"
  FIRST_FLAKE_CLASS="$(jq -r '.flake_class' "$FIRST_EVAL_DIR/summary.json")"
  FIRST_REP_STAGE="$(jq -r '.representative.stage_number // null' "$FIRST_EVAL_DIR/summary.json")"
  FIRST_REP_POINT="$(jq -r '.representative.failure_point' "$FIRST_EVAL_DIR/summary.json")"
  FIRST_REP_ERRORS="$(jq -r '.representative.errors' "$FIRST_EVAL_DIR/summary.json")"
  FIRST_BEST_SCORE="$(jq -r '.best_score' "$FIRST_EVAL_DIR/summary.json")"

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 5: Reviewer (single pass with direct decision parsing)
  # ────────────────────────────────────────────────────────────────────────────
  log_section "Reviewer"
  update_state "review" "running"
  check_stop_signal

  local_assessment="$(compute_assessment "$EVAL_ROOT/baseline/summary.json" "$FIRST_EVAL_DIR/summary.json")"
  log_status "Auto-assessment: $local_assessment"

  REVIEWER_TRANSCRIPT="$RALPH_DIR/reviewer-$CURRENT_ITERATION.transcript.md"

  # Compact context for reviewer (no need for full preamble - just evidence)
  REVIEWER_CONTEXT_FILE="$RALPH_DIR/reviewer-$CURRENT_ITERATION.context.txt"
  cat > "$REVIEWER_CONTEXT_FILE" <<CONTEXT
Ralph loop $LOOP_ID, iteration $CURRENT_ITERATION.

## Evidence Files
- Baseline summary: $EVAL_ROOT/baseline/summary.json
- After summary: $FIRST_EVAL_DIR/summary.json
- Baseline run: $RALPH_DIR/results-baseline.json
- After run: $RALPH_DIR/results-first-$CURRENT_ITERATION.json

## Quick Stats
- Before: stage=$BASE_REP_STAGE score=$BASE_BEST_SCORE
- After: stage=$FIRST_REP_STAGE score=$FIRST_BEST_SCORE flake=$FIRST_FLAKE_CLASS
- Auto-assessment: $local_assessment

## Modified Files
$(jq -r '.structured_output.modified_files[]?' "$IMPLEMENTER_OUT_JSON" 2>/dev/null || echo '(none)')

## Your Task
1. Read the summary files to understand pass rates and failure points
2. Optionally run ./test-e2e.sh once if evidence is unclear (max 1 extra run)
3. End with exactly: "### Decision: KEEP" or "### Decision: REVERT"
CONTEXT

  log_status "Reviewer thinking..."
  echo ""
  # Single pass - stream to console and capture
  ( cd "$WORKDIR" && \
      timeout 240 claude -p \
        --agent "$REVIEWER_AGENT" \
        --model "$REVIEWER_MODEL" \
        --tools "Read,Bash" \
        --allowedTools "Read,Bash" \
        "$(cat "$REVIEWER_CONTEXT_FILE")" \
    ) 2>"$RALPH_DIR/reviewer-$CURRENT_ITERATION.stderr.log" | tee "$REVIEWER_TRANSCRIPT"

  echo ""
  check_stop_signal

  # Parse decision directly from markdown (no extraction LLM call needed)
  DECISION_MARKER="$(grep -E '^### Decision: (KEEP|REVERT)' "$REVIEWER_TRANSCRIPT" 2>/dev/null | tail -n 1 | awk '{print $3}' | tr '[:lower:]' '[:upper:]' || true)"
  [[ "$DECISION_MARKER" != "KEEP" && "$DECISION_MARKER" != "REVERT" ]] && DECISION_MARKER=""

  # If no clear marker, use auto-assessment
  if [[ -z "$DECISION_MARKER" ]]; then
    log_debug "No decision marker found, using auto-assessment"
    case "$local_assessment" in
      FIXED|PROGRESS) DECISION_MARKER="KEEP" ;;
      *) DECISION_MARKER="REVERT" ;;
    esac
  fi

  REVIEWER_DECISION="$DECISION_MARKER"
  REVIEWER_ASSESSMENT="$local_assessment"

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 6: Final evaluation (multi-run) after reviewer refinements
  # ────────────────────────────────────────────────────────────────────────────
  log_section "Final E2E"
  update_state "final_check" "running"

  FINAL_LABEL="final-$CURRENT_ITERATION"
  FINAL_EVAL_DIR="$(run_e2e_eval "$FINAL_LABEL" "$WORKDIR" "$EVAL_RUNS")"
  cp "$FINAL_EVAL_DIR/summary.json" "$RALPH_DIR/summary-final-$CURRENT_ITERATION.json" 2>/dev/null || true
  cp "/tmp/e2e-maze-results.json" "$RALPH_DIR/results-final-$CURRENT_ITERATION.json" 2>/dev/null || true

  FINAL_PASSES="$(passes_threshold "$FINAL_EVAL_DIR/summary.json" "$PASSES_REQUIRED")"
  FINAL_FLAKE="$(jq -r '.flake' "$FINAL_EVAL_DIR/summary.json")"
  FINAL_FLAKE_CLASS="$(jq -r '.flake_class' "$FINAL_EVAL_DIR/summary.json")"
  FINAL_REP_STAGE="$(jq -r '.representative.stage_number // null' "$FINAL_EVAL_DIR/summary.json")"
  FINAL_REP_POINT="$(jq -r '.representative.failure_point' "$FINAL_EVAL_DIR/summary.json")"
  FINAL_REP_ERRORS="$(jq -r '.representative.errors' "$FINAL_EVAL_DIR/summary.json")"
  FINAL_BEST_SCORE="$(jq -r '.best_score' "$FINAL_EVAL_DIR/summary.json")"

  AUTO_ASSESSMENT="$(compute_assessment "$EVAL_ROOT/baseline/summary.json" "$FINAL_EVAL_DIR/summary.json")"

  # Decision guardrails (deterministic overrides)
  DECISION="$REVIEWER_DECISION"

  if [[ "$FINAL_PASSES" == "true" ]]; then
    DECISION="KEEP"
    log_debug "Pass threshold met → KEEP"
  else
    if [[ "$AUTO_ASSESSMENT" == "REGRESSION" ]]; then
      DECISION="REVERT"
      log_debug "Regression detected → REVERT"
    elif [[ "$FINAL_FLAKE" == "true" && "$AUTO_ASSESSMENT" != "PROGRESS" ]]; then
      DECISION="REVERT"
      log_debug "Flaky + no progress → REVERT"
    elif [[ "$FINAL_FLAKE" == "true" && "$AUTO_ASSESSMENT" == "PROGRESS" && "$ALLOW_KEEP_ON_FLAKE_PROGRESS" == "true" ]]; then
      DECISION="$REVIEWER_DECISION"
    fi
  fi

  # Stage progression override - don't revert if we reached a higher stage
  if [[ "$DECISION" == "REVERT" ]]; then
    BASE_STAGE_NUM="${BASE_REP_STAGE:-0}"
    FINAL_STAGE_NUM="${FINAL_REP_STAGE:-0}"
    [[ "$BASE_STAGE_NUM" == "null" ]] && BASE_STAGE_NUM=0
    [[ "$FINAL_STAGE_NUM" == "null" ]] && FINAL_STAGE_NUM=0

    if (( FINAL_STAGE_NUM > BASE_STAGE_NUM )); then
      DECISION="KEEP"
      log_debug "Stage progression ($BASE_STAGE_NUM → $FINAL_STAGE_NUM) → KEEP"
    fi
  fi

  # Modified files list (baseline vs current sandbox)
  compute_modified_files "$WORKDIR" "$MODIFIED_FILES_LIST"

  # Human visual review for Stage 6+ REVERT decisions (v3.4 - human-in-the-loop)
  # Stage 6+ means visual rendering occurred - human can verify what they see
  FINAL_STAGE_INT="${FINAL_REP_STAGE:-0}"
  [[ "$FINAL_STAGE_INT" == "null" ]] && FINAL_STAGE_INT=0

  if [[ "$DECISION" == "REVERT" && "$FINAL_STAGE_INT" -ge 6 ]]; then
    prompt_human_visual_review "/tmp/e2e-maze-screenshot.png"
    # Always REVERT - analyst will interpret the description
    # and decide on next iteration whether visual was actually OK
  fi

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 7: Decision + Log
  # ────────────────────────────────────────────────────────────────────────────
  update_state "decision" "$DECISION"

  # Show decision prominently
  log_section "Decision"
  log_metrics_compare "$BASE_REP_STAGE" "$BASE_BEST_SCORE" "$FINAL_REP_STAGE" "$FINAL_BEST_SCORE"

  if [[ "$DECISION" == "KEEP" ]]; then
    if [[ "$FINAL_PASSES" == "true" && "$FINAL_FLAKE" != "true" ]]; then
      log_decision_fixed
    else
      log_decision_keep
    fi
  else
    log_decision_revert
  fi

  # Write to log file (silent)
  {
    echo "## Iteration $CURRENT_ITERATION"
    echo ""
    echo "| Metric | Value |"
    echo "|--------|-------|"
    echo "| Decision | $DECISION |"
    echo "| Assessment | $AUTO_ASSESSMENT |"
    echo "| Before | stage=$BASE_REP_STAGE score=$BASE_BEST_SCORE |"
    echo "| After | stage=$FINAL_REP_STAGE score=$FINAL_BEST_SCORE |"
    echo "| Pass Rate | $(jq -r '.pass_rate' "$FINAL_EVAL_DIR/summary.json") |"
    echo "| Flake | $FINAL_FLAKE_CLASS |"
    echo ""
    echo "<details><summary>Reviewer Transcript</summary>"
    echo ""
    tail -n 260 "$REVIEWER_TRANSCRIPT" 2>/dev/null || echo "(missing)"
    echo ""
    echo "</details>"
    echo ""
    echo "---"
    echo ""
  } >> "$LOG_FILE"

  # ────────────────────────────────────────────────────────────────────────────
  # Phase 8: KEEP/REVERT + Memory Update
  # ────────────────────────────────────────────────────────────────────────────

  # Extract summary from analyst for memory
  ANALYST_SUMMARY="$(jq -r '.summary // "unknown"' "$ANALYST_STRUCT" 2>/dev/null | head -c 200)"

  if [[ "$DECISION" == "KEEP" ]]; then
    CONSECUTIVE_REVERTS=0

    # Update memory with KEPT fix
    add_memory_kept "$CURRENT_ITERATION" "$ANALYST_SUMMARY"
    update_memory_state "$FINAL_REP_STAGE" "$FINAL_REP_POINT" "$FINAL_BEST_SCORE" "0"

    # Clear failure feedback after KEEP (v3.3 - fresh context)
    clear_failure_feedback

    # Conditional code reviews - skip for test-only or trivial changes
    MODIFIED_FILES="$(tr '\n' ' ' < "$MODIFIED_FILES_LIST" 2>/dev/null || true)"
    NEEDS_REVIEW=false

    # Check if any non-test, non-config files were modified
    if [[ -n "$MODIFIED_FILES" ]]; then
      for f in $MODIFIED_FILES; do
        case "$f" in
          *.spec.ts|*.test.ts|*.test.js|e2e/*|test/*|*.md|*.json|*.txt|*.log) ;;
          *.ts|*.js|*.py|*.rs|*.go|*.java) NEEDS_REVIEW=true; break ;;
        esac
      done
    fi

    if [[ "$NEEDS_REVIEW" == "true" ]]; then
      log_debug "Running code reviews on substantive changes..."
      REVIEW_CONTEXT="Ralph loop $LOOP_ID, iteration $CURRENT_ITERATION.
Modified files: $MODIFIED_FILES
Review for issues. Use severity: [P1], [P2], [P3]."

      ( cd "$WORKDIR" && \
        timeout 180 claude -p \
          --agent "$GESTALT_AGENT" \
          --model "$GESTALT_MODEL" \
          --tools "Read,Edit" \
          --allowedTools "Read,Edit" \
          "$REVIEW_CONTEXT" \
      ) > "$RALPH_DIR/gestalt-review-$CURRENT_ITERATION.md" 2>"$RALPH_DIR/gestalt-$CURRENT_ITERATION.stderr.log" & GESTALT_PID=$!

      ( cd "$WORKDIR" && \
        timeout 180 claude -p \
          --agent "$SECURITY_AGENT" \
          --model "$SECURITY_MODEL" \
          --tools "Read,Edit" \
          --allowedTools "Read,Edit" \
          "$REVIEW_CONTEXT" \
      ) > "$RALPH_DIR/security-review-$CURRENT_ITERATION.md" 2>"$RALPH_DIR/security-$CURRENT_ITERATION.stderr.log" & SECURITY_PID=$!

      wait $GESTALT_PID 2>/dev/null || true
      wait $SECURITY_PID 2>/dev/null || true
    else
      log_debug "Skipping reviews (test/config changes only)"
    fi

    log_debug "Promoting sandbox"
    promote_workdir_to_baseline "$WORKDIR"
    discard_workdir "$WORKDIR"

    # Update baseline evidence to FINAL evidence (so next iter compares correctly)
    rm -rf "$EVAL_ROOT/baseline" 2>/dev/null || true
    mkdir -p "$EVAL_ROOT/baseline"
    cp "$FINAL_EVAL_DIR/summary.json" "$EVAL_ROOT/baseline/summary.json" 2>/dev/null || true
    cp "$RALPH_DIR/results-final-$CURRENT_ITERATION.json" "$RALPH_DIR/results-baseline.json" 2>/dev/null || true

    BASE_REP_STAGE="$FINAL_REP_STAGE"
    BASE_REP_POINT="$FINAL_REP_POINT"
    BASE_REP_ERRORS="$FINAL_REP_ERRORS"
    BASE_BEST_SCORE="$FINAL_BEST_SCORE"
    BASE_FLAKE="$FINAL_FLAKE"

    # Stop early if stable pass
    if [[ "$FINAL_PASSES" == "true" && "$FINAL_FLAKE" != "true" ]]; then
      log_success "Tests passing - loop complete"
      update_state "complete" "success" "{\"note\":\"stable pass\"}"
      break
    elif [[ "$FINAL_PASSES" == "true" ]]; then
      log_warning "Passing but flaky - continuing to stabilize"
    fi

  else
    ((CONSECUTIVE_REVERTS++))

    # Update memory with REVERTED approach (so we don't retry)
    add_memory_reverted "$CURRENT_ITERATION" "$ANALYST_SUMMARY" "$AUTO_ASSESSMENT"
    update_memory_state "$BASE_REP_STAGE" "$BASE_REP_POINT" "$BASE_BEST_SCORE" "$CONSECUTIVE_REVERTS"

    # After 2+ consecutive reverts, mark approach as "do not retry"
    if (( CONSECUTIVE_REVERTS >= 2 )); then
      add_memory_do_not_retry "$ANALYST_SUMMARY"
    fi

    # Write structured failure feedback for next iteration (v3.3/v3.4 with human review)
    MODIFIED_FILES_FOR_FEEDBACK="$(tr '\n' ', ' < "$MODIFIED_FILES_LIST" 2>/dev/null || echo 'unknown')"
    write_failure_feedback \
      "$CURRENT_ITERATION" \
      "$FINAL_REP_STAGE" \
      "$FINAL_REP_POINT" \
      "$AUTO_ASSESSMENT" \
      "$FINAL_BEST_SCORE" \
      "$BASE_BEST_SCORE" \
      "$FINAL_FLAKE_CLASS" \
      "$ANALYST_SUMMARY" \
      "Assessment: $AUTO_ASSESSMENT. No sufficient progress." \
      "$MODIFIED_FILES_FOR_FEEDBACK" \
      "$HUMAN_VISUAL_DESCRIPTION"

    discard_workdir "$WORKDIR"

    if (( CONSECUTIVE_REVERTS >= CONSECUTIVE_REVERT_LIMIT )); then
      log_error "Too many reverts ($CONSECUTIVE_REVERTS) - stopping"
      update_state "complete" "escalated" "{\"note\":\"consecutive reverts\"}"
      break
    fi
  fi

  check_stop_signal
done

# ──────────────────────────────────────────────────────────────────────────────
# FINALIZATION
# ──────────────────────────────────────────────────────────────────────────────

apply_baseline_to_project_root

echo ""
log_header "Loop Complete"
log_status "Loop ID: $LOOP_ID"
log_status "Log: $LOG_FILE"
echo ""

exit 0
