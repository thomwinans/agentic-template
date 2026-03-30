#!/usr/bin/env bash
# =============================================================================
# Agentic Build Orchestrator — Single Sprint
# =============================================================================
# Reads a sprint task file, resolves dependencies, and dispatches tasks to
# Claude Code agents sequentially. Each agent runs with full autonomy.
#
# Usage:
#   ./scripts/build.sh <sprint-file> [--dry-run] [--resume TASK_ID]
#
# Prerequisites:
#   - claude CLI installed and authenticated
#   - jq installed
#   - git initialized in project root
# =============================================================================

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AGENTS_DIR="${PROJECT_ROOT}/.claude/agents"
REPORT_DIR="${PROJECT_ROOT}/.claude/reports"
LOG_DIR="${PROJECT_ROOT}/.claude/logs"
PROGRESS_FILE="${PROJECT_ROOT}/.claude/tasks/progress.json"
SPRINT_FILE="${1:-.claude/tasks/sprint-1.json}"
DRY_RUN=false
RESUME_FROM=""
CLAUDE_MODEL="${CLAUDE_MODEL:-opus}"
CLAUDE_BUDGET="${CLAUDE_BUDGET:-5.00}"

shift || true
while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run) DRY_RUN=true; shift ;;
        --resume) RESUME_FROM="$2"; shift 2 ;;
        --model) CLAUDE_MODEL="$2"; shift 2 ;;
        --budget) CLAUDE_BUDGET="$2"; shift 2 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

if [[ ! "$SPRINT_FILE" = /* ]]; then
    SPRINT_FILE="${PROJECT_ROOT}/${SPRINT_FILE}"
fi

# ── Prerequisites ─────────────────────────────────────────────────────────
check_prereqs() {
    local missing=()
    command -v claude >/dev/null 2>&1 || missing+=("claude")
    command -v jq >/dev/null 2>&1 || missing+=("jq")
    command -v git >/dev/null 2>&1 || missing+=("git")
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "ERROR: Missing required tools: ${missing[*]}"
        exit 1
    fi
    if [[ ! -f "$SPRINT_FILE" ]]; then
        echo "ERROR: Sprint file not found: $SPRINT_FILE"
        exit 1
    fi
}

# ── Logging ───────────────────────────────────────────────────────────────
mkdir -p "$REPORT_DIR" "$LOG_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
REPORT_FILE="${REPORT_DIR}/report_${TIMESTAMP}.md"

log() {
    echo "[$(date '+%H:%M:%S')] $*"
    echo "[$(date '+%H:%M:%S')] $*" >> "${LOG_DIR}/orchestrator_${TIMESTAMP}.log"
}

# ── Progress ──────────────────────────────────────────────────────────────
init_progress() {
    if [[ ! -f "$PROGRESS_FILE" ]]; then
        echo '{}' > "$PROGRESS_FILE"
    fi
}

get_task_status() {
    jq -r --arg id "$1" '.[$id] // "pending"' "$PROGRESS_FILE"
}

set_task_status() {
    local tmp=$(mktemp)
    jq --arg id "$1" --arg status "$2" '.[$id] = $status' "$PROGRESS_FILE" > "$tmp"
    mv "$tmp" "$PROGRESS_FILE"
}

# ── Dependencies ──────────────────────────────────────────────────────────
check_deps_met() {
    local deps
    deps=$(jq -r --arg id "$1" '.tasks[] | select(.id == $id) | .depends_on[]' "$SPRINT_FILE" 2>/dev/null)
    if [[ -z "$deps" ]]; then return 0; fi
    while IFS= read -r dep; do
        if [[ "$(get_task_status "$dep")" != "completed" ]]; then return 1; fi
    done <<< "$deps"
    return 0
}

# ── Task Execution ────────────────────────────────────────────────────────
run_task() {
    local task_id="$1"
    local task_json
    task_json=$(jq -c --arg id "$task_id" '.tasks[] | select(.id == $id)' "$SPRINT_FILE")

    local title agent prompt done_when
    title=$(echo "$task_json" | jq -r '.title')
    agent=$(echo "$task_json" | jq -r '.agent')
    prompt=$(echo "$task_json" | jq -r '.prompt')
    done_when=$(echo "$task_json" | jq -r '.done_when')

    local agent_file="${AGENTS_DIR}/${agent}.md"
    local task_log="${LOG_DIR}/${task_id}_${TIMESTAMP}.log"

    log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    log "TASK: ${task_id} — ${title}"
    log "AGENT: ${agent}"
    log "LOG: ${task_log}"
    log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    if [[ "$DRY_RUN" == "true" ]]; then
        log "DRY RUN — would execute task ${task_id} with agent ${agent}"
        set_task_status "$task_id" "completed"
        return 0
    fi

    set_task_status "$task_id" "in_progress"

    local agent_persona=""
    if [[ -f "$agent_file" ]]; then
        agent_persona=$(cat "$agent_file")
    fi

    local full_prompt
    full_prompt="$(cat <<PROMPT_EOF
${agent_persona}

---

# Current Task: ${task_id} — ${title}

## Instructions

${prompt}

## Done When

${done_when}

## Context

- Working directory: ${PROJECT_ROOT}
- Read the TRD and .claude/CLAUDE.md for full specifications
- All work must compile and pass tests before you finish
- Commit your work with a descriptive message when done

## Important

- Do NOT ask for permission or confirmation — just do the work
- If you encounter an error, diagnose and fix it
- If a dependency is missing, document it in a BLOCKERS.md file and move on
- When finished, create a git commit with message: "[${task_id}] ${title}"
PROMPT_EOF
)"

    local exit_code=0
    claude \
        --print \
        --dangerously-skip-permissions \
        --model "$CLAUDE_MODEL" \
        --verbose \
        --max-budget-usd "$CLAUDE_BUDGET" \
        "$full_prompt" \
        > "$task_log" 2>&1 || exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
        log "COMPLETED: ${task_id}"
        set_task_status "$task_id" "completed"
    else
        log "FAILED: ${task_id} (exit code: ${exit_code})"
        set_task_status "$task_id" "failed"
    fi

    return $exit_code
}

# ── Report ────────────────────────────────────────────────────────────────
generate_report() {
    local sprint_name sprint_desc total_tasks
    sprint_name=$(jq -r '.sprint' "$SPRINT_FILE")
    sprint_desc=$(jq -r '.description' "$SPRINT_FILE")
    total_tasks=$(jq '.tasks | length' "$SPRINT_FILE")

    local completed=0 failed=0 pending=0 skipped=0
    while IFS= read -r task_id; do
        case "$(get_task_status "$task_id")" in
            completed) ((completed++)) ;; failed) ((failed++)) ;;
            skipped) ((skipped++)) ;; *) ((pending++)) ;;
        esac
    done < <(jq -r '.tasks[].id' "$SPRINT_FILE")

    cat > "$REPORT_FILE" <<REPORT_EOF
# Build Report — ${sprint_name}
**Generated**: $(date '+%Y-%m-%d %H:%M:%S')
**Sprint**: ${sprint_name} — ${sprint_desc}

## Summary

| Status | Count |
|--------|-------|
| Completed | ${completed} |
| Failed | ${failed} |
| Pending | ${pending} |
| Skipped | ${skipped} |
| **Total** | **${total_tasks}** |

## Task Details

REPORT_EOF

    while IFS= read -r task_id; do
        local status title agent
        status=$(get_task_status "$task_id")
        title=$(jq -r --arg id "$task_id" '.tasks[] | select(.id == $id) | .title' "$SPRINT_FILE")
        agent=$(jq -r --arg id "$task_id" '.tasks[] | select(.id == $id) | .agent' "$SPRINT_FILE")
        local icon; case "$status" in completed) icon="+";; failed) icon="x";; skipped) icon="-";; *) icon="?";; esac
        echo "- [${icon}] **${task_id}** (${agent}): ${title} — ${status}" >> "$REPORT_FILE"
        if [[ "$status" == "failed" ]]; then
            local tl="${LOG_DIR}/${task_id}_${TIMESTAMP}.log"
            if [[ -f "$tl" ]]; then
                echo '  ```' >> "$REPORT_FILE"
                tail -20 "$tl" | sed 's/^/  /' >> "$REPORT_FILE"
                echo '  ```' >> "$REPORT_FILE"
            fi
        fi
    done < <(jq -r '.tasks[].id' "$SPRINT_FILE")

    echo -e "\n## Log Files\n" >> "$REPORT_FILE"
    echo "- Orchestrator: \`${LOG_DIR}/orchestrator_${TIMESTAMP}.log\`" >> "$REPORT_FILE"
    log "Report: $REPORT_FILE"
}

# ── Main ──────────────────────────────────────────────────────────────────
main() {
    check_prereqs
    init_progress

    local sprint_name total_tasks
    sprint_name=$(jq -r '.sprint' "$SPRINT_FILE")
    total_tasks=$(jq '.tasks | length' "$SPRINT_FILE")

    log "╔══════════════════════════════════════════════════════════╗"
    log "║  Agentic Build — Sprint: ${sprint_name} (${total_tasks} tasks)"
    log "║  Mode: $(if $DRY_RUN; then echo 'DRY RUN'; else echo 'LIVE'; fi)"
    log "║  Model: ${CLAUDE_MODEL}  Budget: \$${CLAUDE_BUDGET}/task"
    log "╚══════════════════════════════════════════════════════════╝"

    if ! git -C "$PROJECT_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
        log "Initializing git repository..."
        git -C "$PROJECT_ROOT" init
        git -C "$PROJECT_ROOT" add -A
        git -C "$PROJECT_ROOT" commit -m "[OPS] Initial commit"
    fi

    local skipping=true
    [[ -z "$RESUME_FROM" ]] && skipping=false

    local max_passes=10 pass=0 all_done=false
    while [[ "$all_done" == "false" && $pass -lt $max_passes ]]; do
        all_done=true; ((pass++))
        log "── Pass ${pass} ──"
        while IFS= read -r task_id; do
            if [[ "$skipping" == "true" ]]; then
                if [[ "$task_id" == "$RESUME_FROM" ]]; then skipping=false
                else [[ "$(get_task_status "$task_id")" != "completed" ]] && set_task_status "$task_id" "skipped"; continue; fi
            fi
            local status; status=$(get_task_status "$task_id")
            [[ "$status" == "completed" || "$status" == "failed" ]] && continue
            if ! check_deps_met "$task_id"; then log "WAITING: ${task_id}"; all_done=false; continue; fi
            run_task "$task_id" || true
            all_done=false
        done < <(jq -r '.tasks[].id' "$SPRINT_FILE")
    done

    while IFS= read -r task_id; do
        local s; s=$(get_task_status "$task_id")
        [[ "$s" == "pending" || "$s" == "in_progress" ]] && set_task_status "$task_id" "blocked"
    done < <(jq -r '.tasks[].id' "$SPRINT_FILE")

    generate_report
    log "═══════════════════════════════════════════════"
    log "  BUILD COMPLETE — Report: ${REPORT_FILE}"
    log "═══════════════════════════════════════════════"
}

main
