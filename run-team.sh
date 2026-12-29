#!/usr/bin/env bash
set -euo pipefail

AGENT_CMD="${AGENT_CMD:-agy}"
MAX_RETRIES="${MAX_RETRIES:-3}"
RESUME_FROM="phase1"
DEPLOY_VERCEL="none"
VERCEL_PROJECT=""
VERCEL_TEAM=""
TARGET_DIR=""
BRAINSTORM_FILE=""
STYLE_REF=""
PAUSE_AFTER_DESIGN=false
VISUAL_CRITIC=false
ALLOW_INCOMPLETE_TASKS=false
ENABLE_GIT=true
IDEA=""
LOG_DIR=".agent/logs"

usage() {
  cat <<'EOF'
Usage: ./run-team.sh [OPTIONS] "<project idea>"

Options:
  --target-dir <dir>         Target project directory (scaffolds .agent/ and .gitignore if missing)
  --agent <cmd>              CLI agent command to invoke (default: agy, or $AGENT_CMD)
  --max-retries <n>          Max Phase 3-4 iterations (default: 3)
  --resume-from <phase>      Start from: phase1 | phase2 | phase3 | phase4 | phase5 (default: phase1)
  --deploy-vercel <mode>     Optional Phase 5 Vercel deploy: none | ask | preview | production (default: none)
  --vercel-project <name>    Optional Vercel project name or ID for Phase 5 deployment
  --vercel-team <team>       Optional Vercel team ID or slug for Phase 5 deployment
  --brainstorm-file <file>   Optional Stage 0 BRAINSTORM_SUMMARY.md path
  --style-ref <file>         Optional first reference image or style-spec .md path
  --pause-after-design       Stop cleanly after Phase 2 for user approval before coding
  --visual-critic            Run Phase 4B Visual Design Critic audit (1440/1024/390px) after QA PASS
  --allow-incomplete-tasks   Accept STATUS: PASS even if unchecked '- [ ]' remain in TASKS.md
  --no-git                   Disable automatic Git init and phase checkpoint commits
  -h, --help                 Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target-dir)
      TARGET_DIR="${2:?Missing value for --target-dir}"
      shift 2
      ;;
    --agent)
      AGENT_CMD="${2:?Missing value for --agent}"
      shift 2
      ;;
    --max-retries)
      MAX_RETRIES="${2:?Missing value for --max-retries}"
      shift 2
      ;;
    --resume-from)
      RESUME_FROM="${2:?Missing value for --resume-from}"
      shift 2
      ;;
    --deploy-vercel)
      DEPLOY_VERCEL="${2:?Missing value for --deploy-vercel}"
      shift 2
      ;;
    --vercel-project)
      VERCEL_PROJECT="${2:?Missing value for --vercel-project}"
      shift 2
      ;;
    --vercel-team)
      VERCEL_TEAM="${2:?Missing value for --vercel-team}"
      shift 2
      ;;
    --brainstorm-file)
      BRAINSTORM_FILE="${2:?Missing value for --brainstorm-file}"
      shift 2
      ;;
    --style-ref)
      STYLE_REF="${2:?Missing value for --style-ref}"
      shift 2
      ;;
    --pause-after-design)
      PAUSE_AFTER_DESIGN=true
      shift
      ;;
    --visual-critic)
      VISUAL_CRITIC=true
      shift
      ;;
    --allow-incomplete-tasks)
      ALLOW_INCOMPLETE_TASKS=true
      shift
      ;;
    --no-git)
      ENABLE_GIT=false
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      IDEA="$*"
      break
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
    *)
      if [[ -z "$IDEA" ]]; then
        IDEA="$1"
      else
        IDEA="$IDEA $1"
      fi
      shift
      ;;
  esac
done

case "$RESUME_FROM" in
  phase1|phase2|phase3|phase4|phase5) ;;
  *)
    echo "Invalid --resume-from value: $RESUME_FROM (expected phase1|phase2|phase3|phase4|phase5)" >&2
    exit 1
    ;;
esac

case "$DEPLOY_VERCEL" in
  none|ask|preview|production) ;;
  *)
    echo "Invalid --deploy-vercel value: $DEPLOY_VERCEL (expected none|ask|preview|production)" >&2
    exit 1
    ;;
esac

if [[ "$RESUME_FROM" == "phase5" && "$DEPLOY_VERCEL" == "none" ]]; then
  DEPLOY_VERCEL="ask"
fi

if [[ "$RESUME_FROM" == "phase1" && -z "$IDEA" && -z "$BRAINSTORM_FILE" ]]; then
  echo "Error: Project idea or --brainstorm-file is required when starting from phase1." >&2
  usage
  exit 1
fi

if [[ -n "$BRAINSTORM_FILE" ]]; then
  if [[ ! -f "$BRAINSTORM_FILE" ]]; then
    echo "FATAL: --brainstorm-file not found: $BRAINSTORM_FILE" >&2
    exit 1
  fi
  BRAINSTORM_FILE="$(cd "$(dirname "$BRAINSTORM_FILE")" && pwd)/$(basename "$BRAINSTORM_FILE")"
fi

if [[ -n "$STYLE_REF" ]]; then
  if [[ ! -f "$STYLE_REF" ]]; then
    echo "FATAL: --style-ref not found: $STYLE_REF" >&2
    exit 1
  fi
  STYLE_REF="$(cd "$(dirname "$STYLE_REF")" && pwd)/$(basename "$STYLE_REF")"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ensure_gitignore() {
  local gi=".gitignore"
  touch "$gi"
  local entries=(
    ".agent/logs/"
    ".env"
    ".env.*"
    "!.env.example"
    "node_modules/"
    "__pycache__/"
    "*.py[cod]"
    ".venv/"
    "venv/"
    "dist/"
    "build/"
    ".pytest_cache/"
    "coverage/"
    "*.db"
    "*.sqlite"
    "*.sqlite3"
  )
  for entry in "${entries[@]}"; do
    if ! grep -qxF "$entry" "$gi"; then
      printf '%s\n' "$entry" >> "$gi"
    fi
  done
}

if [[ -n "$TARGET_DIR" ]]; then
  TEMPLATE_ROOT="$PWD"
  if [[ ! -d "$TEMPLATE_ROOT/.agent/roles" && -d "$SCRIPT_DIR/.agent/roles" ]]; then
    TEMPLATE_ROOT="$SCRIPT_DIR"
  fi
  mkdir -p "$TARGET_DIR/.agent/roles" "$TARGET_DIR/.agent/workflows" "$TARGET_DIR/.agent/prompts"
  if [[ -d "$TEMPLATE_ROOT/.agent/roles" ]]; then
    cp -rn "$TEMPLATE_ROOT/.agent/roles/." "$TARGET_DIR/.agent/roles/" 2>/dev/null || \
      cp -r "$TEMPLATE_ROOT/.agent/roles/." "$TARGET_DIR/.agent/roles/"
  fi
  if [[ -d "$TEMPLATE_ROOT/.agent/workflows" ]]; then
    cp -rn "$TEMPLATE_ROOT/.agent/workflows/." "$TARGET_DIR/.agent/workflows/" 2>/dev/null || \
      cp -r "$TEMPLATE_ROOT/.agent/workflows/." "$TARGET_DIR/.agent/workflows/"
  fi
  if [[ -d "$TEMPLATE_ROOT/.agent/prompts" ]]; then
    cp -rn "$TEMPLATE_ROOT/.agent/prompts/." "$TARGET_DIR/.agent/prompts/" 2>/dev/null || \
      cp -r "$TEMPLATE_ROOT/.agent/prompts/." "$TARGET_DIR/.agent/prompts/"
  fi
  if [[ -f "$TEMPLATE_ROOT/.gitignore" && ! -f "$TARGET_DIR/.gitignore" ]]; then
    cp "$TEMPLATE_ROOT/.gitignore" "$TARGET_DIR/.gitignore"
  fi
  cd "$TARGET_DIR"
  ensure_gitignore
fi

if [[ "$RESUME_FROM" != "phase5" ]]; then
  for req in .agent/roles/pm.md .agent/roles/uiux.md .agent/roles/programmer.md .agent/roles/qc.md; do
    if [[ ! -s "$req" ]]; then
      echo "FATAL: Missing or empty role file: $req" >&2
      exit 1
    fi
  done
fi

if ! command -v "$AGENT_CMD" >/dev/null 2>&1; then
  echo "FATAL: CLI command '$AGENT_CMD' not found in PATH." >&2
  exit 1
fi

mkdir -p "$LOG_DIR"

if [[ -n "$BRAINSTORM_FILE" && "$BRAINSTORM_FILE" != "$PWD/BRAINSTORM_SUMMARY.md" ]]; then
  cp "$BRAINSTORM_FILE" BRAINSTORM_SUMMARY.md
fi

if [[ -n "$STYLE_REF" ]]; then
  mkdir -p design
  style_base="$(basename "$STYLE_REF")"
  style_ext="${style_base##*.}"
  style_ext_lower="${style_ext,,}"
  if [[ "$style_ext_lower" == "md" ]]; then
    if [[ "$STYLE_REF" != "$PWD/design/STYLE_REFERENCE.md" ]]; then
      cp "$STYLE_REF" design/STYLE_REFERENCE.md
    fi
  else
    if [[ "$style_base" != *.* ]]; then style_ext_lower="png"; fi
    dst_ref="$PWD/design/reference-image.${style_ext_lower}"
    if [[ "$STYLE_REF" != "$dst_ref" ]]; then
      cp "$STYLE_REF" "$dst_ref"
    fi
  fi
fi

require_non_empty() {
  local phase_name="$1"
  shift
  for f in "$@"; do
    if [[ ! -s "$f" ]]; then
      echo "FATAL: Gate failed after $phase_name — '$f' is missing or empty." >&2
      exit 1
    fi
  done
}

git_checkpoint() {
  local msg="$1"
  if [[ "$ENABLE_GIT" != true ]] || ! command -v git >/dev/null 2>&1; then
    return 0
  fi
  ensure_gitignore
  if [[ ! -d .git ]]; then
    git init -q
  fi
  git add -A
  if ! git diff --cached --quiet; then
    git -c user.name="${GIT_AUTHOR_NAME:-agent-purnomo}" \
        -c user.email="${GIT_AUTHOR_EMAIL:-agent-purnomo@local}" \
        commit -q -m "checkpoint: $msg" || true
  fi
}

is_qa_pass() {
  [[ -s QA_REPORT.md ]] || return 1
  awk 'NF{line=$0} END{gsub(/\r/,"",line); gsub(/^[ \t]+|[ \t]+$/,"",line); exit !(line=="STATUS: PASS")}' QA_REPORT.md
}

is_visual_pass() {
  [[ -s VISUAL_AUDIT.md ]] || return 1
  awk 'NF{line=$0} END{gsub(/\r/,"",line); gsub(/^[ \t]+|[ \t]+$/,"",line); exit !(line=="STATUS: PASS")}' VISUAL_AUDIT.md
}

is_deploy_pass() {
  [[ -s DEPLOY_REPORT.md ]] || return 1
  awk 'NF{line=$0} END{gsub(/\r/,"",line); gsub(/^[ \t]+|[ \t]+$/,"",line); exit !(line=="STATUS: DEPLOYED")}' DEPLOY_REPORT.md
}

run_deploy_phase() {
  if ! is_qa_pass; then
    echo "FATAL: Phase 5 Vercel deploy blocked — ./QA_REPORT.md is missing or does not end with STATUS: PASS." >&2
    exit 1
  fi

  local target="$DEPLOY_VERCEL"
  if [[ "$target" == "ask" ]]; then
    local choice=""
    read -r -p "Deploy to Vercel? [p]review / [P]roduction / [s]kip (default: skip): " choice || true
    case "$choice" in
      p|preview) target="preview" ;;
      P|prod|production) target="production" ;;
      *) target="none" ;;
    esac
  fi

  if [[ "$target" == "none" ]]; then
    echo "=== [SKIP] Phase 5 Vercel deployment skipped by user. ==="
    return 0
  fi

  if [[ ! -s .agent/roles/deployer.md ]]; then
    echo "FATAL: Missing or empty role file for deployer: .agent/roles/deployer.md" >&2
    exit 1
  fi

  if [[ -f DEPLOY_REPORT.md ]]; then
    mv DEPLOY_REPORT.md "$LOG_DIR/DEPLOY_REPORT.before.md"
  fi

  echo "=== [PHASE 5] Release Engineer -> Vercel Deploy ($target) ==="
  local deploy_prompt
  deploy_prompt="$(cat .agent/roles/deployer.md)

Read ./QA_REPORT.md, ./PRD.md, ./TASKS.md, .env.example (if present), and project config files.
Deploy target: ${target} (use vercel MCP; omit target for preview, set target to production for production)."
  if [[ -n "$VERCEL_PROJECT" ]]; then
    deploy_prompt="${deploy_prompt}
Vercel project name/ID: ${VERCEL_PROJECT}"
  fi
  if [[ -n "$VERCEL_TEAM" ]]; then
    deploy_prompt="${deploy_prompt}
Vercel team ID/slug: ${VERCEL_TEAM}"
  fi
  deploy_prompt="${deploy_prompt}
Do not modify source code or specs. Write ./DEPLOY_REPORT.md ending strictly with STATUS: DEPLOYED or STATUS: FAILED."

  run_agent "$LOG_DIR/phase5_deploy.log" "$deploy_prompt"
  require_non_empty "Phase 5 (Vercel $target)" DEPLOY_REPORT.md
  cp DEPLOY_REPORT.md "$LOG_DIR/DEPLOY_REPORT.md"
  git_checkpoint "phase-5-vercel-${target}"

  if is_deploy_pass; then
    echo "=== [SUCCESS] Vercel $target deployment completed! See ./DEPLOY_REPORT.md ==="
    return 0
  fi
  echo "=== [FAIL] Vercel $target deployment failed. See ./DEPLOY_REPORT.md and $LOG_DIR/phase5_deploy.log ==="
  return 1
}

count_unchecked_tasks() {
  if [[ ! -s TASKS.md ]]; then
    echo 0
    return 0
  fi
  grep -cE '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' TASKS.md || true
}

count_total_criteria() {
  if [[ ! -s TASKS.md ]]; then
    echo 0
    return 0
  fi
  grep -cE '^[[:space:]]*-[[:space:]]*\[[ xX]\]' TASKS.md || true
}

freeze_specs() {
  cp PRD.md "$LOG_DIR/PRD.frozen.md"
  cp DESIGN_SPEC.md "$LOG_DIR/DESIGN_SPEC.frozen.md"
  cp TASKS.md "$LOG_DIR/TASKS.frozen.md"
  HAS_FROZEN_STYLE_REF=false
  HAS_FROZEN_TOKENS=false
  HAS_FROZEN_IA=false
  HAS_FROZEN_MOCKUP=false
  if [[ -f design/STYLE_REFERENCE.md ]]; then
    cp design/STYLE_REFERENCE.md "$LOG_DIR/STYLE_REFERENCE.frozen.md"
    HAS_FROZEN_STYLE_REF=true
  fi
  if [[ -f design/tokens.json ]]; then
    cp design/tokens.json "$LOG_DIR/tokens.frozen.json"
    HAS_FROZEN_TOKENS=true
  fi
  if [[ -f design/IA_BLUEPRINT.md ]]; then
    cp design/IA_BLUEPRINT.md "$LOG_DIR/IA_BLUEPRINT.frozen.md"
    HAS_FROZEN_IA=true
  fi
  if [[ -f design/mockup.figcraft ]]; then
    cp design/mockup.figcraft "$LOG_DIR/mockup.frozen.figcraft"
    HAS_FROZEN_MOCKUP=true
  fi
  FROZEN_CRITERIA_COUNT="$(count_total_criteria)"
}

enforce_spec_integrity() {
  if ! cmp -s PRD.md "$LOG_DIR/PRD.frozen.md" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered PRD.md to frozen Phase-1 snapshot ==="
    cp "$LOG_DIR/PRD.frozen.md" PRD.md
  fi
  if ! cmp -s DESIGN_SPEC.md "$LOG_DIR/DESIGN_SPEC.frozen.md" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered DESIGN_SPEC.md to frozen Phase-2 snapshot ==="
    cp "$LOG_DIR/DESIGN_SPEC.frozen.md" DESIGN_SPEC.md
  fi
  if [[ "$HAS_FROZEN_STYLE_REF" == true ]] && ! cmp -s design/STYLE_REFERENCE.md "$LOG_DIR/STYLE_REFERENCE.frozen.md" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/STYLE_REFERENCE.md to frozen snapshot ==="
    mkdir -p design
    cp "$LOG_DIR/STYLE_REFERENCE.frozen.md" design/STYLE_REFERENCE.md
  fi
  if [[ "$HAS_FROZEN_TOKENS" == true ]] && ! cmp -s design/tokens.json "$LOG_DIR/tokens.frozen.json" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/tokens.json to frozen snapshot ==="
    mkdir -p design
    cp "$LOG_DIR/tokens.frozen.json" design/tokens.json
  fi
  if [[ "$HAS_FROZEN_IA" == true ]] && ! cmp -s design/IA_BLUEPRINT.md "$LOG_DIR/IA_BLUEPRINT.frozen.md" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/IA_BLUEPRINT.md to frozen snapshot ==="
    mkdir -p design
    cp "$LOG_DIR/IA_BLUEPRINT.frozen.md" design/IA_BLUEPRINT.md
  fi
  if [[ "$HAS_FROZEN_MOCKUP" == true ]] && ! cmp -s design/mockup.figcraft "$LOG_DIR/mockup.frozen.figcraft" 2>/dev/null; then
    echo "=== [SECURITY/INTEGRITY WARN] Restoring tampered design/mockup.figcraft to frozen snapshot ==="
    mkdir -p design
    cp "$LOG_DIR/mockup.frozen.figcraft" design/mockup.figcraft
  fi
  local cur_count
  cur_count="$(count_total_criteria)"
  if [[ "$cur_count" -lt "$FROZEN_CRITERIA_COUNT" ]]; then
    echo "=== [SECURITY/INTEGRITY WARN] Criteria count dropped ($cur_count < $FROZEN_CRITERIA_COUNT) in TASKS.md! Restoring frozen TASKS.md ==="
    cp "$LOG_DIR/TASKS.frozen.md" TASKS.md
  fi
}

build_programmer_prompt() {
  local iter="$1"
  local base_prompt
  base_prompt="$(cat .agent/roles/programmer.md)

Read ./PRD.md, ./TASKS.md, ./DESIGN_SPEC.md, ./design/STYLE_REFERENCE.md (if present), ./design/mockup.figcraft / ./design/mockup-preview.png (if present), and ./QA_REPORT.md (if present). Implement pending tasks or fix logged bugs, match the style tokens and FigCraft mockup faithfully without modifying them, update verified checkboxes in ./TASKS.md, and verify build/typecheck in terminal."

  if [[ "$iter" -le 1 && ! -f QA_REPORT.md ]]; then
    printf '%s' "$base_prompt"
    return 0
  fi

  local unchecked_list=""
  if [[ -s TASKS.md ]]; then
    unchecked_list="$(grep -E '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' TASKS.md | head -n 25 || true)"
  fi

  local bug_list=""
  if [[ -s QA_REPORT.md ]]; then
    bug_list="$(grep -E '(^### BUG-|CRITICAL|MAJOR)' QA_REPORT.md | head -n 25 || true)"
  fi

  printf '%s' "$base_prompt"
  if [[ -n "$bug_list" || -n "$unchecked_list" ]]; then
    printf '\n\n=== FOCUSED RETRY CONTEXT (ITERATION %s) ===\n' "$iter"
    if [[ -n "$bug_list" ]]; then
      printf 'ACTIVE QA DEFECTS TO FIX FIRST:\n%s\n\n' "$bug_list"
    fi
    if [[ -n "$unchecked_list" ]]; then
      printf 'REMAINING UNCHECKED TASKS:\n%s\n' "$unchecked_list"
    fi
  fi
}

run_agent() {
  local log_file="$1"
  local prompt_text="$2"
  local agent_base
  agent_base="$(basename "$AGENT_CMD")"
  agent_base="${agent_base,,}"
  case "$agent_base" in
    agy|claude)
      "$AGENT_CMD" --dangerously-skip-permissions -p "$prompt_text" 2>&1 | tee "$log_file"
      ;;
    gemini)
      "$AGENT_CMD" --yolo -p "$prompt_text" 2>&1 | tee "$log_file"
      ;;
    codex)
      "$AGENT_CMD" --full-auto "$prompt_text" 2>&1 | tee "$log_file"
      ;;
    *)
      "$AGENT_CMD" -p "$prompt_text" 2>&1 | tee "$log_file"
      ;;
  esac
  local rc="${PIPESTATUS[0]}"
  if [[ "$rc" -ne 0 ]]; then
    return "$rc"
  fi
  if grep -qE '(insufficient_quota|invalid_api_key|exceeded your current quota|^(Error|FATAL|Exception):[[:space:]]*(RateLimitError|AuthenticationError|QuotaExceeded))' "$log_file"; then
    echo "FATAL: Detected silent fatal CLI/API error in $log_file" >&2
    return 1
  fi
  return 0
}

if [[ "$RESUME_FROM" == "phase1" ]]; then
  echo "=== [PHASE 1] Project Manager -> PRD.md & TASKS.md ==="
  PM_EXTRA=""
  if [[ -f BRAINSTORM_SUMMARY.md ]]; then
    PM_EXTRA="${PM_EXTRA}

Read approved Stage 0 decisions from ./BRAINSTORM_SUMMARY.md first."
  fi
  if [[ -f design/STYLE_REFERENCE.md ]]; then
    PM_EXTRA="${PM_EXTRA}
Align UI scope and tone notes with ./design/STYLE_REFERENCE.md."
  fi
  IDEA_BODY="${IDEA:-(Follow the approved specification in ./BRAINSTORM_SUMMARY.md)}"
  PM_PROMPT="$(cat .agent/roles/pm.md)${PM_EXTRA}

USER REQUEST:
$IDEA_BODY"
  run_agent "$LOG_DIR/phase1.log" "$PM_PROMPT"
  require_non_empty "Phase 1" PRD.md TASKS.md
  git_checkpoint "phase-1-prd-and-tasks"
fi

if [[ "$RESUME_FROM" == "phase1" || "$RESUME_FROM" == "phase2" ]]; then
  require_non_empty "Phase 2 precondition" PRD.md TASKS.md
  echo "=== [PHASE 2] UI/UX Designer -> FigCraft Mockup & DESIGN_SPEC.md ==="
  UIUX_CONTEXT="Read ./PRD.md and ./TASKS.md from the current directory."
  if [[ -f BRAINSTORM_SUMMARY.md ]]; then
    UIUX_CONTEXT="$UIUX_CONTEXT Also read ./BRAINSTORM_SUMMARY.md for approved UX context."
  fi
  if [[ -f design/STYLE_REFERENCE.md ]]; then
    UIUX_CONTEXT="$UIUX_CONTEXT Clone visual style DNA faithfully from ./design/STYLE_REFERENCE.md."
  fi
  REF_IMG="$(find design -maxdepth 1 -type f -name 'reference-image.*' 2>/dev/null | head -n 1 || true)"
  if [[ -n "$REF_IMG" ]]; then
    if [[ -f design/STYLE_REFERENCE.md ]]; then
      UIUX_CONTEXT="$UIUX_CONTEXT Primary reference image is at ./$REF_IMG."
    else
      UIUX_CONTEXT="$UIUX_CONTEXT First extract visual style DNA from ./$REF_IMG using ./.agent/prompts/universal-style-clone.md into ./design/STYLE_REFERENCE.md."
    fi
  fi
  UIUX_CONTEXT="$UIUX_CONTEXT For UI projects, design the visual mockup in FigCraft first (./design/mockup.figcraft and ./design/mockup-preview.png via FigCraft MCP or figcraft-cli; set fill: 'none' on transparent wrappers and verify with screenshot + design.audit), then generate ./DESIGN_SPEC.md."
  UIUX_PROMPT="$(cat .agent/roles/uiux.md)

$UIUX_CONTEXT"
  run_agent "$LOG_DIR/phase2.log" "$UIUX_PROMPT"
  require_non_empty "Phase 2" DESIGN_SPEC.md
  git_checkpoint "phase-2-design-spec"

  if [[ "$PAUSE_AFTER_DESIGN" == true ]]; then
    echo "=== [PAUSED AFTER DESIGN] User Approval Gate ==="
    echo "Review ./design/mockup-preview.png (or ./design/mockup.figcraft) and ./DESIGN_SPEC.md."
    echo "To approve and continue to Programmer & QC, run with: --resume-from phase3"
    exit 0
  fi
fi

if [[ "$RESUME_FROM" == "phase5" ]]; then
  if run_deploy_phase; then
    exit 0
  fi
  exit 1
fi

require_non_empty "Phase 3 precondition" PRD.md TASKS.md DESIGN_SPEC.md
freeze_specs

for i in $(seq 1 "$MAX_RETRIES"); do
  if [[ "$i" -eq 1 && "$RESUME_FROM" == "phase4" ]]; then
    echo "=== [SKIP] Resuming directly at Phase 4 (Iteration $i/$MAX_RETRIES) ==="
  else
    echo "=== [PHASE 3 - Iteration $i/$MAX_RETRIES] Programmer -> Implementation & Build ==="
    PROG_PROMPT="$(build_programmer_prompt "$i")"
    run_agent "$LOG_DIR/phase3_iter${i}.log" "$PROG_PROMPT"
    enforce_spec_integrity
    git_checkpoint "phase-3-iter-${i}"
  fi

  # Archive stale QA_REPORT.md before Phase 4 so previous verdicts cannot leak
  if [[ -f QA_REPORT.md ]]; then
    mv QA_REPORT.md "$LOG_DIR/QA_REPORT.before-iter${i}.md"
  fi

  echo "=== [PHASE 4 - Iteration $i/$MAX_RETRIES] QC Tester -> Automated Test & Audit ==="
  QC_PROMPT="$(cat .agent/roles/qc.md)

Read ./PRD.md, ./TASKS.md, ./DESIGN_SPEC.md, ./design/STYLE_REFERENCE.md (if present), and ./design/mockup-preview.png (if present). Write and run automated tests safely in terminal (no hanging servers or leaked ports), then write a fresh ./QA_REPORT.md ending with STATUS: PASS or STATUS: FAIL."
  run_agent "$LOG_DIR/phase4_iter${i}.log" "$QC_PROMPT"
  require_non_empty "Phase 4 (Iteration $i)" QA_REPORT.md

  QA_OK=false
  if is_qa_pass; then
    UNCHECKED_COUNT="$(count_unchecked_tasks)"
    if [[ "$UNCHECKED_COUNT" -eq 0 || "$ALLOW_INCOMPLETE_TASKS" == true ]]; then
      QA_OK=true
    else
      echo "=== [WARN] QA_REPORT.md returned STATUS: PASS, but $UNCHECKED_COUNT unchecked item(s) remain in TASKS.md! ==="
      printf '\n\n## Backlog Completion Gate Failure\n- **Severity:** `MAJOR`\n- **Detail:** %s unchecked acceptance criteria remain in `./TASKS.md`.\n\nSTATUS: FAIL\n' "$UNCHECKED_COUNT" >> QA_REPORT.md
    fi
  fi

  cp QA_REPORT.md "$LOG_DIR/QA_REPORT.iter${i}.md"
  git_checkpoint "phase-4-iter-${i}"

  if [[ "$QA_OK" == true && "$VISUAL_CRITIC" == true ]]; then
    if [[ ! -s .agent/roles/visual-critic.md ]]; then
      echo "FATAL: Missing or empty role file for visual-critic: .agent/roles/visual-critic.md" >&2
      exit 1
    fi
    if [[ -f VISUAL_AUDIT.md ]]; then
      mv VISUAL_AUDIT.md "$LOG_DIR/VISUAL_AUDIT.before-iter${i}.md"
    fi
    echo "=== [PHASE 4B - Iteration $i/$MAX_RETRIES] Visual Critic -> Multimodal Studio Audit ==="
    VC_PROMPT="$(cat .agent/roles/visual-critic.md)

Read ./design/STYLE_REFERENCE.md, ./design/tokens.json, ./design/IA_BLUEPRINT.md, ./DESIGN_SPEC.md, and inspect real rendered screenshots across 1440x900, 1024x768, and 390x844 (all shipped themes). Score against the 100-point rubric (>= 88 & 0 P0 to PASS) and write a fresh ./VISUAL_AUDIT.md ending strictly with STATUS: PASS or STATUS: FAIL."
    run_agent "$LOG_DIR/phase4b_visual_iter${i}.log" "$VC_PROMPT"
    require_non_empty "Phase 4B Visual Critic (Iteration $i)" VISUAL_AUDIT.md
    cp VISUAL_AUDIT.md "$LOG_DIR/VISUAL_AUDIT.iter${i}.md"
    git_checkpoint "phase-4b-visual-iter-${i}"
    if ! is_visual_pass; then
      echo "=== [FAIL] Visual Critic reported STATUS: FAIL on iteration $i. Routing back to Programmer... ==="
      QA_OK=false
    fi
  fi

  if [[ "$QA_OK" == true ]]; then
    echo "=== [SUCCESS] Passed QC, Spec Integrity, and Backlog Gate on iteration $i! ==="
    if [[ "$DEPLOY_VERCEL" != "none" ]]; then
      if run_deploy_phase; then
        exit 0
      fi
      exit 1
    fi
    exit 0
  fi

  echo "=== [FAIL] Defects or unfinished tasks remain on iteration $i. Routing back to Programmer... ==="
done

echo "=== [STOP] Reached max retries ($MAX_RETRIES). Inspect QA_REPORT.md and $LOG_DIR/ for remaining defects. ==="
exit 1
