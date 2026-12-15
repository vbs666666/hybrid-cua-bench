#!/usr/bin/env bash
# Screen a candidate upstream project directory for Hybrid CUA benchmark suitability.
# Read-only check: reports size, license presence, file inventory across code/configs/3D/media,
# and potential offline/reproducibility red flags (.git, large blobs, network refs, hardcoded paths).
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -lt 1 ]]; then
  echo "Usage: $0 <path-to-candidate-project>" >&2
  [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && exit 0 || exit 1
fi

if [[ ! -d "$1" ]]; then
  echo "FAIL: Candidate path is not a directory: $1" >&2
  exit 2
fi

PROJ="$(cd "$1" && pwd)"

echo "=== Hybrid CUA Candidate Project Screening ==="
echo "Path: $PROJ"

# 1. Total Size & Top-level Footprint
TOTAL_SIZE="$(du -sh "$PROJ" | awk '{print $1}')"
echo "Total Size: $TOTAL_SIZE"

# 2. License Check
LICENSE_FILE="$(find "$PROJ" -maxdepth 2 -iname 'LICENSE*' -o -iname 'COPYING*' | head -n 1 || true)"
if [[ -n "$LICENSE_FILE" ]]; then
  echo "License File: ${LICENSE_FILE#$PROJ/}"
else
  echo "License File: MISSING (verify open-source compatibility manually)"
fi

# 3. General File Inventory
CODE_COUNT="$(find "$PROJ" -not -path '*/.git/*' \( -name '*.py' -o -name '*.cpp' -o -name '*.cc' -o -name '*.c' -o -name '*.h' -o -name '*.hpp' -o -name '*.rs' -o -name '*.ts' -o -name '*.js' -o -name '*.cs' -o -name '*.sh' \) | wc -l | tr -d ' ')"
CONFIG_COUNT="$(find "$PROJ" -not -path '*/.git/*' \( -name '*.yaml' -o -name '*.yml' -o -name '*.json' -o -name '*.toml' -o -name '*.xml' -o -name '*.urdf' -o -name '*.xacro' -o -name '*.sdf' -o -name '*.mjcf' -o -name '*.cfg' -o -name '*.ini' \) | wc -l | tr -d ' ')"
CAD_3D_COUNT="$(find "$PROJ" -not -path '*/.git/*' \( -iname '*.step' -o -iname '*.stp' -o -iname '*.FCStd' -o -iname '*.blend' -o -iname '*.stl' -o -iname '*.obj' -o -iname '*.fbx' -o -iname '*.glb' -o -iname '*.gltf' -o -iname '*.dae' -o -iname '*.usd' -o -iname '*.usda' \) | wc -l | tr -d ' ')"
MEDIA_COUNT="$(find "$PROJ" -not -path '*/.git/*' \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.tga' -o -iname '*.exr' -o -iname '*.wav' -o -iname '*.ogg' -o -iname '*.mp3' \) | wc -l | tr -d ' ')"
TEST_COUNT="$(find "$PROJ" -not -path '*/.git/*' \( -iname '*test*' -o -iname '*launch*' \) -type f | wc -l | tr -d ' ')"

echo "Inventory:"
echo "  Source scripts/code:    $CODE_COUNT"
echo "  Configs/specs/models:   $CONFIG_COUNT"
echo "  CAD / 3D assets:        $CAD_3D_COUNT"
echo "  2D / Audio media:       $MEDIA_COUNT"
echo "  Test / launch files:    $TEST_COUNT"

# 4. Technical & Reproducibility Red Flags
echo "Red Flag Checks:"
HAS_WARN=0

if [[ -d "$PROJ/.git" ]]; then
  echo "  [WARN] .git directory exists — MUST strip before packaging into environment/project/"
  HAS_WARN=1
fi

LARGE_FILES="$(find "$PROJ" -not -path '*/.git/*' -type f -size +50M | head -n 5 || true)"
if [[ -n "$LARGE_FILES" ]]; then
  echo "  [WARN] Files > 50 MB detected (container footprint risk):"
  echo "$LARGE_FILES" | sed "s|^$PROJ/|         |"
  HAS_WARN=1
fi

NET_REFS="$({ grep -rniE 'https?://[^[:space:]"'"'"']+\.(zip|tar|gz|whl|deb|onnx|pt|pth|ckpt|stl|obj|usd)|requests\.(get|post)|urllib\.request|curl\s+-|wget\s+' "$PROJ" --exclude-dir=.git --include='*.py' --include='*.sh' --include='*.cmake' --include='CMakeLists.txt' --include='*.yaml' --include='*.yml' 2>/dev/null || true; } | wc -l | tr -d ' ')"
if [[ "$NET_REFS" -gt 0 ]]; then
  echo "  [WARN] $NET_REFS potential runtime download/network references detected — verify 100% offline execution"
  HAS_WARN=1
fi

ABS_HOME_REFS="$({ grep -rnE '/Users/[A-Za-z0-9._-]+/|/home/[A-Za-z0-9._-]+/' "$PROJ" --exclude-dir=.git 2>/dev/null || true; } | wc -l | tr -d ' ')"
if [[ "$ABS_HOME_REFS" -gt 0 ]]; then
  echo "  [WARN] $ABS_HOME_REFS hardcoded local home paths (/Users/... or /home/...) detected"
  HAS_WARN=1
fi

DEMO_DIRS="$(find "$PROJ" -maxdepth 2 -not -path '*/.git*' -type d \( -iname '*demo*' -o -iname '*tutorial*' -o -iname '*sample*' -o -iname '*example*' -o -iname '*template*' \) | head -n 5 || true)"
if [[ -n "$DEMO_DIRS" ]]; then
  echo "  [WARN] Demo/tutorial/template-like directories found — verify real end-to-end engineering depth:"
  echo "$DEMO_DIRS" | sed "s|^$PROJ/|         |"
  HAS_WARN=1
fi

if [[ "$HAS_WARN" -eq 0 ]]; then
  echo "  [OK] No obvious .git / bloat / offline / hardcoded-path / skeleton-project red flags found."
fi

echo ""
echo "NEXT (Mandatory Interactive/Runtime Gate): Static inventory cannot measure physical fidelity or real engineering depth."
echo "Launch an isolated copy in the target toolchain and verify end-to-end execution offline before adopting."
