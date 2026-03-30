#!/usr/bin/env bash
# =============================================================================
# Agentic Full Build — Runs all sprints in sequence
# =============================================================================
# Chains all sprint files. Skips completed sprints. Commits after each.
# Stops on failure by default.
#
# Usage:
#   ./scripts/build-all.sh [--continue-on-failure] [--start-from SPRINT]
# =============================================================================

set -uo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TASKS_DIR="${PROJECT_ROOT}/.claude/tasks"
REPORT_DIR="${PROJECT_ROOT}/.claude/reports"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
MASTER_REPORT="${REPORT_DIR}/master-report_${TIMESTAMP}.md"
CONTINUE_ON_FAILURE=false
START_FROM=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --continue-on-failure) CONTINUE_ON_FAILURE=true; shift ;;
        --start-from) START_FROM="$2"; shift 2 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
done

# ── Sprint list — add your sprint files here in order ─────────────────────
SPRINTS=(
    # "sprint-1.json"
    # "sprint-2.json"
    # Add sprint files as you create them
)

# Auto-discover sprint files if the array is empty
if [[ ${#SPRINTS[@]} -eq 0 ]]; then
    while IFS= read -r f; do
        SPRINTS+=("$(basename "$f")")
    done < <(ls "${TASKS_DIR}"/sprint-*.json 2>/dev/null | sort -V)
fi

mkdir -p "$REPORT_DIR"

log() { echo "[$(date '+%H:%M:%S')] $*"; }

cat > "$MASTER_REPORT" <<EOF
# Master Build Report
**Started**: $(date '+%Y-%m-%d %H:%M:%S')
**Mode**: $(if $CONTINUE_ON_FAILURE; then echo 'Continue on failure'; else echo 'Stop on failure'; fi)

## Sprint Results

| Sprint | Status | Completed | Failed | Duration |
|--------|--------|-----------|--------|----------|
EOF

total_sprints=0 passed_sprints=0 failed_sprints=0 skipped_sprints=0
skipping=true
[[ -z "$START_FROM" ]] && skipping=false
overall_start=$(date +%s)

for sprint_file in "${SPRINTS[@]}"; do
    sprint_path="${TASKS_DIR}/${sprint_file}"
    [[ ! -f "$sprint_path" ]] && continue

    sprint_name=$(jq -r '.sprint' "$sprint_path")
    total_tasks=$(jq '.tasks | length' "$sprint_path")
    ((total_sprints++))

    # Handle --start-from
    if [[ "$skipping" == "true" ]]; then
        if [[ "$sprint_name" == "$START_FROM" ]]; then skipping=false
        else
            log "SKIP: ${sprint_name}"; echo "| ${sprint_name} | Skipped | — | — | — |" >> "$MASTER_REPORT"
            ((skipped_sprints++)); continue
        fi
    fi

    # Check if already completed
    all_done=true
    while IFS= read -r tid; do
        [[ "$(jq -r --arg id "$tid" '.[$id] // "pending"' "${TASKS_DIR}/progress.json")" != "completed" ]] && all_done=false && break
    done < <(jq -r '.tasks[].id' "$sprint_path")
    if [[ "$all_done" == "true" ]]; then
        log "DONE: ${sprint_name}"; echo "| ${sprint_name} | Already done | ${total_tasks} | 0 | — |" >> "$MASTER_REPORT"
        ((passed_sprints++)); continue
    fi

    log ""; log "═══ SPRINT: ${sprint_name} (${total_tasks} tasks) ═══"
    sprint_start=$(date +%s)

    "${PROJECT_ROOT}/scripts/build.sh" "$sprint_path"

    sprint_end=$(date +%s)
    dur=$(( sprint_end - sprint_start ))
    mins=$(( dur / 60 )); secs=$(( dur % 60 ))

    completed=0; failed=0
    while IFS= read -r tid; do
        case "$(jq -r --arg id "$tid" '.[$id] // "pending"' "${TASKS_DIR}/progress.json")" in
            completed) ((completed++)) ;; failed|blocked) ((failed++)) ;; esac
    done < <(jq -r '.tasks[].id' "$sprint_path")

    if [[ $failed -eq 0 ]]; then
        ((passed_sprints++))
        echo "| ${sprint_name} | PASSED | ${completed} | 0 | ${mins}m ${secs}s |" >> "$MASTER_REPORT"
        cd "$PROJECT_ROOT"
        if [[ -n "$(git status --porcelain)" ]]; then
            git add -A && git commit -m "[OPS] Sprint ${sprint_name} completed" && git push origin main 2>/dev/null || true
        fi
    else
        ((failed_sprints++))
        echo "| ${sprint_name} | FAILED | ${completed} | ${failed} | ${mins}m ${secs}s |" >> "$MASTER_REPORT"
        if [[ "$CONTINUE_ON_FAILURE" == "false" ]]; then
            echo -e "\n**Stopped at Sprint ${sprint_name}.** Use \`--start-from ${sprint_name}\` to resume." >> "$MASTER_REPORT"
            log "STOPPED at ${sprint_name}. Report: ${MASTER_REPORT}"; exit 1
        fi
    fi
done

overall_end=$(date +%s); total=$(( overall_end - overall_start ))
hrs=$(( total / 3600 )); mins=$(( (total % 3600) / 60 ))

cat >> "$MASTER_REPORT" <<EOF

## Summary
- Passed: ${passed_sprints} | Failed: ${failed_sprints} | Skipped: ${skipped_sprints}
- Duration: ${hrs}h ${mins}m
- Ended: $(date '+%Y-%m-%d %H:%M:%S')
EOF

log "═══ COMPLETE — Passed: ${passed_sprints} Failed: ${failed_sprints} (${hrs}h ${mins}m) ═══"
log "Report: ${MASTER_REPORT}"
