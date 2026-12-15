#!/usr/bin/env bash
# End-to-end isolated verification gate for a Hybrid CUA Harbor task:
#   0. instruction.md strict quality lint (lint_instruction.py --strict)
#   1. Baseline check (reward == 0.0, regression == 1.0, all gate_* == 1, channel_violation == 0, hygiene_* == 0)
#   2. Oracle check   (1..N isolated runs: reward == 1.0, regression == 1.0, all gate_* == 1, channel_violation == 0, hygiene_* == 0, all stage_*/milestone_*/cap_* == 1.0)
#   3. Optional rubric cross-audit & task.toml [metadata] check (estimated_agent_steps, work_type_ratio sync)
#   4. harbor lint <task_dir>
#   5. rubrics/<task>.md presence gate (hard fail if missing)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINT_INSTRUCTION_PY="$SCRIPT_DIR/../../hybrid-cua-instruction-design/scripts/lint_instruction.py"

usage() {
  cat <<'EOF'
Usage:
  verify_task.sh <task_dir> [--mode baseline|oracle|both] [--oracle-runs <N>] [--profile <path>] [--skip-lint]

Options:
  task_dir            Path to Harbor task directory (e.g., tasks/<task-name>)
  --mode <mode>       Which verification stages to run: baseline | oracle | both (default: both)
  --oracle-runs <N>   Number of independent isolated oracle runs (overrides profile.toml verify.oracle_runs)
  --profile <path>    Optional path to .hybrid-cua/profile.toml (auto-discovered by walking up from task_dir)
  --skip-lint         Skip `harbor lint <task_dir>` check

Environment:
  HARBOR_BIN                 Optional explicit path to harbor CLI binary
  MIN_ESTIMATED_AGENT_STEPS  Optional minimum estimated_agent_steps override (default: profile or 200; 0 disables)
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -lt 1 ]]; then
  usage
  exit 0
fi

TASK_DIR=""
MODE="both"
ORACLE_RUNS=1
ORACLE_RUNS_SET=0
PROFILE_PATH=""
SKIP_LINT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --mode)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --mode requires one of: baseline, oracle, both." >&2
        exit 2
      fi
      MODE="$2"
      shift 2
      ;;
    --oracle-runs)
      if [[ $# -lt 2 || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: --oracle-runs requires a positive integer." >&2
        exit 2
      fi
      ORACLE_RUNS="$2"
      ORACLE_RUNS_SET=1
      shift 2
      ;;
    --profile)
      if [[ $# -lt 2 ]]; then
        echo "ERROR: --profile requires a file path." >&2
        exit 2
      fi
      PROFILE_PATH="$2"
      shift 2
      ;;
    --skip-lint)
      SKIP_LINT=1
      shift
      ;;
    *)
      if [[ -z "$TASK_DIR" ]]; then
        TASK_DIR="$1"
      else
        echo "ERROR: Unexpected argument: $1" >&2
        usage >&2
        exit 2
      fi
      shift
      ;;
  esac
done

case "$MODE" in
  baseline|oracle|both) ;;
  *)
    echo "ERROR: Invalid --mode '$MODE'. Expected baseline, oracle, or both." >&2
    exit 2
    ;;
esac

TASK_DIR="$(cd "$TASK_DIR" && pwd)"
SRC_PROJECT="$TASK_DIR/environment/project"
SOLVE_SCRIPT="$TASK_DIR/solution/solve.sh"
TEST_SCRIPT="$TASK_DIR/tests/test.sh"
TASK_TOML="$TASK_DIR/task.toml"
INST_MD="$TASK_DIR/instruction.md"

for req in "$SRC_PROJECT" "$TEST_SCRIPT" "$TASK_TOML" "$INST_MD"; do
  if [[ ! -e "$req" ]]; then
    echo "ERROR: Missing required task file/directory: $req" >&2
    exit 1
  fi
done
if [[ "$MODE" != "baseline" && ! -f "$SOLVE_SCRIPT" ]]; then
  echo "ERROR: Missing oracle solve script: $SOLVE_SCRIPT" >&2
  exit 1
fi

SOURCE_ASSETS_DIR=""
if [[ -d "$TASK_DIR/environment/source_assets" ]]; then
  SOURCE_ASSETS_DIR="$TASK_DIR/environment/source_assets"
elif [[ -d "$TASK_DIR/environment/art_source" ]]; then
  SOURCE_ASSETS_DIR="$TASK_DIR/environment/art_source"
fi

# Auto-discover .hybrid-cua/profile.toml unless explicitly specified
if [[ -z "$PROFILE_PATH" ]]; then
  _CUR="$TASK_DIR"
  while true; do
    if [[ -f "$_CUR/.hybrid-cua/profile.toml" ]]; then
      PROFILE_PATH="$_CUR/.hybrid-cua/profile.toml"
      break
    fi
    _NEXT="$(dirname "$_CUR")"
    [[ "$_NEXT" == "$_CUR" ]] && break
    _CUR="$_NEXT"
  done
elif [[ ! -f "$PROFILE_PATH" ]]; then
  echo "ERROR: Specified profile not found: $PROFILE_PATH" >&2
  exit 2
fi

PROFILE_ORACLE_RUNS=1
PROFILE_MIN_STEPS=200
REQUIRE_STRICT_TXT=0
REQUIRE_RUBRIC_DOC=1

if [[ -n "$PROFILE_PATH" ]]; then
  echo "=== Using project profile: $PROFILE_PATH ==="
  read -r PROFILE_ORACLE_RUNS PROFILE_MIN_STEPS REQUIRE_STRICT_TXT REQUIRE_RUBRIC_DOC <<EOF
$(python3 -c '
import pathlib, re, sys
raw = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
v = {}
try:
    import tomllib
    data = tomllib.loads(raw)
    if isinstance(data.get("verify"), dict):
        v = data["verify"]
except ModuleNotFoundError:
    m = re.search(r"(?ms)^\[verify\]\s*(.*?)(?=^\[|\Z)", raw)
    if m:
        for line in m.group(1).splitlines():
            line = line.split("#", 1)[0].strip()
            if "=" not in line:
                continue
            k, val = [x.strip() for x in line.split("=", 1)]
            if val in ("true", "false"):
                v[k] = (val == "true")
            elif re.fullmatch(r"-?\d+", val):
                v[k] = int(val)
print(
    int(v.get("oracle_runs", 1)),
    int(v.get("min_estimated_agent_steps", 200)),
    1 if v.get("require_strict_pass_txt", False) else 0,
    1 if v.get("require_rubric_doc", True) else 0,
)
' "$PROFILE_PATH")
EOF
fi

if [[ "$ORACLE_RUNS_SET" -eq 0 ]]; then
  ORACLE_RUNS="$PROFILE_ORACLE_RUNS"
fi
EFFECTIVE_MIN_STEPS="${MIN_ESTIMATED_AGENT_STEPS:-$PROFILE_MIN_STEPS}"

echo "=== [Gate 0/5] Running instruction.md Quality Lint (--strict) ==="
if [[ -n "$PROFILE_PATH" ]]; then
  python3 "$LINT_INSTRUCTION_PY" --strict --profile "$PROFILE_PATH" "$INST_MD"
else
  python3 "$LINT_INSTRUCTION_PY" --strict "$INST_MD"
fi

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/hybrid_cua_verify.XXXXXX")"
cleanup() {
  rm -rf "$WORK_TMP"
}
trap cleanup EXIT

prepare_copy() {
  local dest_proj="$1"
  local dest_art="$2"
  rm -rf "$dest_proj" "$dest_art"
  mkdir -p "$dest_proj" "$dest_art"
  cp -R "$SRC_PROJECT/." "$dest_proj/"
}

LAST_CHECKS_JSON=""
LAST_LOGS_DIR=""

if [[ "$MODE" == "baseline" || "$MODE" == "both" ]]; then
  echo ""
  echo "=== [Gate 1/5] Running Baseline Verification ==="
  BASE_PROJ="$WORK_TMP/project_baseline"
  BASE_ART="$WORK_TMP/artifacts_baseline"
  BASE_LOGS="$WORK_TMP/logs_baseline"
  prepare_copy "$BASE_PROJ" "$BASE_ART"
  mkdir -p "$BASE_LOGS"

  if [[ -n "$SOURCE_ASSETS_DIR" ]]; then
    PROJECT_PATH="$BASE_PROJ" ARTIFACTS_PATH="$BASE_ART" SOURCE_ASSETS_PATH="$SOURCE_ASSETS_DIR" VERIFIER_LOG_DIR="$BASE_LOGS" bash "$TEST_SCRIPT"
  else
    PROJECT_PATH="$BASE_PROJ" ARTIFACTS_PATH="$BASE_ART" VERIFIER_LOG_DIR="$BASE_LOGS" bash "$TEST_SCRIPT"
  fi
  LAST_CHECKS_JSON="$BASE_LOGS/checks.json"
  LAST_LOGS_DIR="$BASE_LOGS"

  python3 - "$BASE_LOGS/reward.json" "$BASE_LOGS/checks.json" "$BASE_LOGS/reward.txt" "$REQUIRE_STRICT_TXT" <<'PY'
import json, pathlib, sys

reward = json.loads(pathlib.Path(sys.argv[1]).read_text())
checks_path = pathlib.Path(sys.argv[2])
checks = json.loads(checks_path.read_text()) if checks_path.is_file() else {}
strict_txt_path = pathlib.Path(sys.argv[3])
require_strict_txt = sys.argv[4] == "1"
errors = []

if require_strict_txt:
    if not strict_txt_path.is_file():
        errors.append("reward.txt missing (required by profile verify.require_strict_pass_txt)")
    elif abs(float(strict_txt_path.read_text().strip()) - 0.0) > 1e-4:
        errors.append(f"reward.txt={strict_txt_path.read_text().strip()} (expected 0)")

for key, val in sorted(reward.items()):
    if key.startswith("gate_") and val != 1:
        errors.append(f"{key}={val} (expected 1)")
    if key.startswith("hygiene_") and int(val) != 0:
        errors.append(f"{key}={val} (expected 0)")

if "channel_violation" in reward and reward.get("channel_violation") != 0:
    errors.append(f"channel_violation={reward.get('channel_violation')} (expected 0)")
if "regression" in reward and abs(float(reward.get("regression", -1)) - 1.0) > 1e-4:
    errors.append(f"regression={reward.get('regression')} (expected 1.0)")
if abs(float(reward.get("reward", -1)) - 0.0) > 1e-4:
    errors.append(f"reward={reward.get('reward')} (expected 0.0)")

if errors:
    print("FAIL: Baseline verification failed:")
    for e in errors:
        print("  -", e)
    failed_reg = [c["name"] for c in checks.get("checks", []) if "regression" in c.get("categories", []) and not c.get("passed")]
    passed_work = [c["name"] for c in checks.get("checks", []) if "regression" not in c.get("categories", []) and c.get("passed")]
    if failed_reg:
        print("  Failed regression checks:", failed_reg)
    if passed_work:
        print("  Unexpectedly passed work checks on baseline:", passed_work)
    sys.exit(1)

print("PASS: Baseline gate satisfied (reward=0.0, all structural/regression/hygiene gates clean).")
PY
fi

if [[ "$MODE" == "oracle" || "$MODE" == "both" ]]; then
  for run_idx in $(seq 1 "$ORACLE_RUNS"); do
    echo ""
    echo "=== [Gate 2/5] Applying Oracle & Running Verification (run ${run_idx}/${ORACLE_RUNS}) ==="
    ORA_PROJ="$WORK_TMP/project_oracle_${run_idx}"
    ORA_ART="$WORK_TMP/artifacts_oracle_${run_idx}"
    ORA_LOGS="$WORK_TMP/logs_oracle_${run_idx}"
    prepare_copy "$ORA_PROJ" "$ORA_ART"
    mkdir -p "$ORA_LOGS"

    if [[ -n "$SOURCE_ASSETS_DIR" ]]; then
      ORACLE_LOG_FILE="$ORA_LOGS/oracle_build.log" PROJECT_PATH="$ORA_PROJ" ARTIFACTS_PATH="$ORA_ART" SOURCE_ASSETS_PATH="$SOURCE_ASSETS_DIR" bash "$SOLVE_SCRIPT"
      PROJECT_PATH="$ORA_PROJ" ARTIFACTS_PATH="$ORA_ART" SOURCE_ASSETS_PATH="$SOURCE_ASSETS_DIR" VERIFIER_LOG_DIR="$ORA_LOGS" bash "$TEST_SCRIPT"
    else
      ORACLE_LOG_FILE="$ORA_LOGS/oracle_build.log" PROJECT_PATH="$ORA_PROJ" ARTIFACTS_PATH="$ORA_ART" bash "$SOLVE_SCRIPT"
      PROJECT_PATH="$ORA_PROJ" ARTIFACTS_PATH="$ORA_ART" VERIFIER_LOG_DIR="$ORA_LOGS" bash "$TEST_SCRIPT"
    fi
    LAST_CHECKS_JSON="$ORA_LOGS/checks.json"
    LAST_LOGS_DIR="$ORA_LOGS"

    python3 - "$ORA_LOGS/reward.json" "$ORA_LOGS/checks.json" "$run_idx" "$ORA_LOGS/reward.txt" "$REQUIRE_STRICT_TXT" <<'PY'
import json, pathlib, sys

reward = json.loads(pathlib.Path(sys.argv[1]).read_text())
checks_path = pathlib.Path(sys.argv[2])
checks = json.loads(checks_path.read_text()) if checks_path.is_file() else {}
run_idx = sys.argv[3]
strict_txt_path = pathlib.Path(sys.argv[4])
require_strict_txt = sys.argv[5] == "1"
errors = []

if require_strict_txt:
    if not strict_txt_path.is_file():
        errors.append("reward.txt missing (required by profile verify.require_strict_pass_txt)")
    elif abs(float(strict_txt_path.read_text().strip()) - 1.0) > 1e-4:
        errors.append(f"reward.txt={strict_txt_path.read_text().strip()} (expected 1)")

for key, val in sorted(reward.items()):
    if key.startswith("gate_") and val != 1:
        errors.append(f"{key}={val} (expected 1)")
    if key.startswith("hygiene_") and int(val) != 0:
        errors.append(f"{key}={val} (expected 0)")
    if (key.startswith("cap_") or key.startswith("milestone_") or key.startswith("stage_")) and abs(float(val) - 1.0) > 1e-4:
        errors.append(f"{key}={val} (expected 1.0)")

if "channel_violation" in reward and reward.get("channel_violation") != 0:
    errors.append(f"channel_violation={reward.get('channel_violation')} (expected 0)")
if "regression" in reward and abs(float(reward.get("regression", -1)) - 1.0) > 1e-4:
    errors.append(f"regression={reward.get('regression')} (expected 1.0)")
if abs(float(reward.get("reward", -1)) - 1.0) > 1e-4:
    errors.append(f"reward={reward.get('reward')} (expected 1.0)")
if "functional_pass_rate" in reward and abs(float(reward.get("functional_pass_rate", -1)) - 1.0) > 1e-4:
    errors.append(f"functional_pass_rate={reward.get('functional_pass_rate')} (expected 1.0)")
for lock_key in ("dependency_locked_count", "static_gated_count"):
    if lock_key in reward and int(reward.get(lock_key, 0)) != 0:
        errors.append(f"{lock_key}={reward.get(lock_key)} (expected 0)")

if errors:
    print(f"FAIL: Oracle verification failed (run {run_idx}):")
    for e in errors:
        print("  -", e)
    for c in checks.get("checks", []):
        eff_ok = c.get("effective_passed", c.get("passed", False))
        is_cont = bool(c.get("is_continuous"))
        eff_sc = float(c.get("effective_score", 1.0 if eff_ok else 0.0))
        if not eff_ok or (is_cont and eff_sc < 0.999):
            tag = " [LOCKED]" if c.get("dependency_locked") else (f" [SCORE={eff_sc:.4f}]" if is_cont else "")
            detail = c.get("lock_reason") or c.get("message", "")
            print(f"  FAILED [{c.get('suite', '?')}] {c.get('name', '?')}{tag}: {detail}")
    sys.exit(1)

total_checks = len(checks.get("checks", []))
print(f"PASS: Oracle gate run {run_idx} satisfied (reward=1.0, {total_checks}/{total_checks} checks passed).")
PY
  done
fi

echo ""
echo "=== [Gate 3/5] Checking task.toml Metadata & Rubric Sync ==="
REPO_ROOT="$(cd "$TASK_DIR/../.." 2>/dev/null && pwd || pwd)"
if [[ -f "$TASK_DIR/tests/rubric.json" && -f "$REPO_ROOT/scripts/check_verifier.py" ]]; then
  python3 "$REPO_ROOT/scripts/check_verifier.py" audit --rubric "$TASK_DIR/tests/rubric.json" --xml-dir "$LAST_LOGS_DIR"
fi
python3 - "$TASK_TOML" "$LAST_CHECKS_JSON" "$EFFECTIVE_MIN_STEPS" <<'PY'
import json, pathlib, re, sys

toml_path = pathlib.Path(sys.argv[1])
checks_path = pathlib.Path(sys.argv[2])
min_steps = int(sys.argv[3])
checks = json.loads(checks_path.read_text()) if checks_path.is_file() else {}
actual_ratio = checks.get("work_type_ratio", {})
work_counts = checks.get("work_type_counts", {})
total_work_checks = sum(int(v) for v in work_counts.values())

try:
    import tomllib
    data = tomllib.loads(toml_path.read_text(encoding="utf-8"))
    meta = data.get("metadata", {})
    declared_ratio = meta.get("work_type_ratio", {})
    est_steps = meta.get("estimated_agent_steps")
except ModuleNotFoundError:
    text = toml_path.read_text(encoding="utf-8")
    meta_match = re.search(r"(?ms)^\[metadata\]\s*(.*?)(?=^\[|\Z)", text)
    meta_text = meta_match.group(1) if meta_match else text

    m = re.search(r"work_type_ratio\s*=\s*\{([^}]*)\}", meta_text)
    declared_ratio = {}
    if m:
        for pair in m.group(1).split(","):
            if "=" in pair:
                k, v = pair.split("=", 1)
                declared_ratio[k.strip().strip('"').strip("'")] = float(v.strip())

    est_match = re.search(r"(?m)^\s*estimated_agent_steps\s*=\s*([^\s#]+)", meta_text)
    est_steps = None
    if est_match:
        raw_est = est_match.group(1).strip()
        try:
            est_steps = int(raw_est)
        except ValueError:
            est_steps = raw_est

if min_steps > 0 and est_steps is not None:
    if isinstance(est_steps, bool) or not isinstance(est_steps, int) or est_steps < min_steps:
        print(f"FAIL: [metadata].estimated_agent_steps={est_steps!r} must be an integer >= {min_steps}.")
        sys.exit(1)

if actual_ratio or declared_ratio:
    if set(declared_ratio.keys()) != set(actual_ratio.keys()):
        print(f"FAIL: work_type_ratio keys mismatch.\n  task.toml:   {declared_ratio}\n  checks.json: {actual_ratio}")
        sys.exit(1)
    for key in sorted(actual_ratio.keys()):
        d_val = float(declared_ratio[key])
        a_val = float(actual_ratio[key])
        if abs(d_val - a_val) > 1e-4:
            print(f"FAIL: work_type_ratio[{key}] mismatch: task.toml={d_val}, checks.json={a_val}")
            sys.exit(1)

print(
    f"PASS: metadata gate satisfied (estimated_agent_steps={est_steps}, "
    f"non_regression_checks={total_work_checks}, work_type_ratio={actual_ratio})"
)
PY

if [[ "$SKIP_LINT" -eq 0 ]]; then
  echo ""
  echo "=== [Gate 4/5] Running Harbor Lint ==="
  REPO_ROOT="$(cd "$TASK_DIR/../.." 2>/dev/null && pwd || pwd)"
  if [[ -n "${HARBOR_BIN:-}" && -x "${HARBOR_BIN}" ]]; then
    HARBOR_EXEC="$HARBOR_BIN"
  elif [[ -x "$REPO_ROOT/.venv/bin/harbor" ]]; then
    HARBOR_EXEC="$REPO_ROOT/.venv/bin/harbor"
  elif command -v harbor >/dev/null 2>&1; then
    HARBOR_EXEC="$(command -v harbor)"
  else
    echo "ERROR: harbor CLI not found (set HARBOR_BIN, activate .venv, or pass --skip-lint)." >&2
    exit 1
  fi
  "$HARBOR_EXEC" lint "$TASK_DIR"
  echo "PASS: harbor lint succeeded."
else
  echo ""
  echo "=== [Gate 4/5] Skipping Harbor Lint (--skip-lint) ==="
fi

echo ""
echo "=== [Gate 5/5] Rubric Presence Check ==="
if [[ "$REQUIRE_RUBRIC_DOC" -eq 0 ]]; then
  echo "SKIP: rubrics/<task>.md check disabled by profile."
else
  REPO_ROOT="$(cd "$TASK_DIR/../.." 2>/dev/null && pwd || pwd)"
  TASK_SLUG="$(basename "$TASK_DIR")"
  if [[ -f "$REPO_ROOT/rubrics/${TASK_SLUG}.md" ]]; then
    echo "PASS: rubrics/${TASK_SLUG}.md found."
  else
    echo "FAIL: rubrics/${TASK_SLUG}.md not found; document exact verifier formulas & boundaries there." >&2
    exit 1
  fi
fi

echo ""
echo "ALL SELECTED VERIFICATION GATES PASSED."
