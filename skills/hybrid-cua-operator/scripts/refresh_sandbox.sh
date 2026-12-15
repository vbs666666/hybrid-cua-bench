#!/usr/bin/env bash
# Reset an isolated verification sandbox copy of a Hybrid CUA Harbor task from environment/project
# and apply solution/solve.sh without touching environment/project or base_projects.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  refresh_sandbox.sh <task_dir> [sandbox_dir]

Arguments:
  task_dir      Path to Harbor task directory (must contain environment/project and solution/solve.sh)
  sandbox_dir   Target isolated workspace directory (default: ./sandbox/<task_name>)
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -lt 1 ]]; then
  usage
  exit 0
fi

TASK_DIR=""
SANDBOX_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [[ -z "$TASK_DIR" ]]; then
        TASK_DIR="$1"
      elif [[ -z "$SANDBOX_DIR" ]]; then
        SANDBOX_DIR="$1"
      else
        echo "ERROR: Unexpected argument: $1" >&2
        usage >&2
        exit 2
      fi
      shift
      ;;
  esac
done

TASK_DIR="$(cd "$TASK_DIR" && pwd)"
TASK_NAME="$(basename "$TASK_DIR")"
SRC_PROJECT="$TASK_DIR/environment/project"
SOLVE_SCRIPT="$TASK_DIR/solution/solve.sh"

if [[ ! -d "$SRC_PROJECT" ]]; then
  echo "ERROR: Invalid task environment project directory: $SRC_PROJECT" >&2
  exit 1
fi
if [[ ! -f "$SOLVE_SCRIPT" ]]; then
  echo "ERROR: Oracle solve script not found: $SOLVE_SCRIPT" >&2
  exit 1
fi

if [[ -z "$SANDBOX_DIR" ]]; then
  REPO_ROOT="$(cd "$TASK_DIR/../.." 2>/dev/null && pwd || pwd)"
  SANDBOX_DIR="$REPO_ROOT/sandbox/$TASK_NAME"
else
  mkdir -p "$(dirname "$SANDBOX_DIR")"
  SANDBOX_DIR="$(cd "$(dirname "$SANDBOX_DIR")" && pwd)/$(basename "$SANDBOX_DIR")"
fi

echo "=== Refreshing isolated sandbox workspace: $SANDBOX_DIR ==="
rm -rf "$SANDBOX_DIR"
mkdir -p "$SANDBOX_DIR"
cp -R "$SRC_PROJECT/." "$SANDBOX_DIR/"

SOURCE_ASSETS_DIR=""
if [[ -d "$TASK_DIR/environment/source_assets" ]]; then
  SOURCE_ASSETS_DIR="$TASK_DIR/environment/source_assets"
elif [[ -d "$TASK_DIR/environment/art_source" ]]; then
  SOURCE_ASSETS_DIR="$TASK_DIR/environment/art_source"
fi

ARTIFACTS_SANDBOX_DIR="$SANDBOX_DIR/.artifacts"
mkdir -p "$ARTIFACTS_SANDBOX_DIR"

echo "=== Applying oracle solution via $SOLVE_SCRIPT ==="
if [[ -n "$SOURCE_ASSETS_DIR" ]]; then
  PROJECT_PATH="$SANDBOX_DIR" \
  SOURCE_ASSETS_PATH="$SOURCE_ASSETS_DIR" \
  ARTIFACTS_PATH="$ARTIFACTS_SANDBOX_DIR" \
  bash "$SOLVE_SCRIPT"
else
  PROJECT_PATH="$SANDBOX_DIR" \
  ARTIFACTS_PATH="$ARTIFACTS_SANDBOX_DIR" \
  bash "$SOLVE_SCRIPT"
fi

echo ""
echo "Isolated verification sandbox refreshed cleanly at:"
echo "  $SANDBOX_DIR"
echo "Artifacts directory:"
echo "  $ARTIFACTS_SANDBOX_DIR"
