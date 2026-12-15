#!/usr/bin/env python3
"""Read-only Harbor trial / job trajectory digest for Hybrid CUA benchmarks (v2.0.0).

Inspects a single Harbor trial directory (e.g. jobs/<job>/<task>__<id>) or a parent job
directory containing multiple trials, and prints a concise four-layer diagnostic summary:
  1. Reward & milestone / capability / work-type breakdown + failed checks
  2. Channel & anti-cheat telemetry from bridge_audit.json / audit.json
  3. Stage / pipeline metrics (when present)
  4. ATIF-v1.8 agent/trajectory.json step, token, tool-call, and error-loop statistics
"""

from __future__ import annotations

import argparse
import collections
import json
import pathlib
import sys
from typing import Any


def _load_json(path: pathlib.Path) -> dict[str, Any] | None:
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else None
    except Exception:
        return None


def _discover_trials(target: pathlib.Path) -> list[pathlib.Path]:
    if (target / "verifier").is_dir() or (target / "agent").is_dir():
        return [target]
    trials = [
        p
        for p in sorted(target.iterdir())
        if p.is_dir() and ((p / "verifier").is_dir() or (p / "agent").is_dir())
    ]
    return trials


def _analyze_trajectory(traj_path: pathlib.Path) -> dict[str, Any] | None:
    data = _load_json(traj_path)
    if not data:
        return None
    steps = data.get("steps") or []
    agent_info = data.get("agent") or {}

    tool_counts: collections.Counter[str] = collections.Counter()
    bash_cmd_prefixes: collections.Counter[str] = collections.Counter()
    error_obs = 0
    prompt_tokens = 0
    completion_tokens = 0
    cached_tokens = 0
    agent_steps = 0

    for st in steps:
        if not isinstance(st, dict):
            continue
        if st.get("source") == "agent":
            agent_steps += 1
        metrics = st.get("metrics") or {}
        if isinstance(metrics, dict):
            prompt_tokens += int(metrics.get("prompt_tokens") or 0)
            completion_tokens += int(metrics.get("completion_tokens") or 0)
            cached_tokens += int(metrics.get("cached_tokens") or 0)

        for tc in st.get("tool_calls") or []:
            if not isinstance(tc, dict):
                continue
            fn = str(tc.get("function_name") or tc.get("name") or "unknown")
            tool_counts[fn] += 1
            args = tc.get("arguments") or {}
            if fn in ("bash", "shell", "run_command") and isinstance(args, dict):
                cmd = str(args.get("command") or "").strip()
                first_tok = cmd.split()[0] if cmd.split() else ""
                if first_tok:
                    bash_cmd_prefixes[first_tok] += 1

        obs = st.get("observation") or {}
        for res in obs.get("results") or []:
            if not isinstance(res, dict):
                continue
            extra = res.get("extra") or {}
            status = str(extra.get("status") or "").lower()
            content = str(res.get("content") or "")
            if status in ("error", "failed", "timeout") or "HTTP 403" in content or "ERROR:" in content:
                error_obs += 1

    return {
        "schema_version": data.get("schema_version"),
        "agent_name": agent_info.get("name"),
        "model_name": agent_info.get("model_name"),
        "total_steps": len(steps),
        "agent_steps": agent_steps,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
        "cached_tokens": cached_tokens,
        "tool_counts": dict(tool_counts.most_common(10)),
        "top_shell_bins": dict(bash_cmd_prefixes.most_common(8)),
        "error_observations": error_obs,
    }


def _summarize_trial(trial_dir: pathlib.Path, max_fails: int) -> None:
    verifier_dir = trial_dir / "verifier"
    agent_dir = trial_dir / "agent"

    reward = _load_json(verifier_dir / "reward.json") or {}
    checks_doc = _load_json(verifier_dir / "checks.json") or {}
    bridge = _load_json(verifier_dir / "bridge_audit.json") or {}
    audit = _load_json(verifier_dir / "audit.json") or {}
    traj = _analyze_trajectory(agent_dir / "trajectory.json")

    print("=" * 78)
    print(f"Trial: {trial_dir}")
    if traj:
        print(
            f"Agent: {traj['agent_name']} / {traj['model_name']} "
            f"(schema={traj['schema_version']}, steps={traj['agent_steps']}/{traj['total_steps']}, "
            f"tokens in={traj['prompt_tokens']:,} cached={traj['cached_tokens']:,} out={traj['completion_tokens']:,})"
        )
    exc_file = trial_dir / "exception.txt"
    if exc_file.is_file():
        first_line = exc_file.read_text(encoding="utf-8", errors="ignore").splitlines()[:1]
        print(f"Exception: {first_line[0] if first_line else '(non-empty exception.txt)'}")

    if reward:
        locked_cnt = reward.get("dependency_locked_count", reward.get("static_gated_count", 0))
        print(
            f"Score: reward={reward.get('reward')} | func={reward.get('functional_passed')}/{reward.get('functional_total')} "
            f"({reward.get('functional_pass_rate')}) | reg={reward.get('regression_passed')}/{reward.get('regression_total')} "
            f"({reward.get('regression')}) | locked={locked_cnt}"
        )
        gate_items = [f"{k.removeprefix('gate_')}={v}" for k, v in sorted(reward.items()) if k.startswith("gate_")]
        hygiene_items = [f"{k}={v}" for k, v in sorted(reward.items()) if k.startswith("hygiene_")]
        if "channel_violation" in reward:
            gate_items.append(f"viol={reward.get('channel_violation')}")
        gate_items.extend(hygiene_items)
        if gate_items:
            print("Gates: " + " ".join(gate_items))
        milestones = {k: v for k, v in sorted(reward.items()) if k.startswith("milestone_")}
        works = {k: v for k, v in sorted(reward.items()) if k.startswith("work_")}
        stages = {k: v for k, v in sorted(reward.items()) if k.startswith("stage_")}
        if stages:
            print("Stages:     " + ", ".join(f"{k}={v}" for k, v in stages.items()))
        if milestones:
            print("Milestones: " + ", ".join(f"{k}={v}" for k, v in milestones.items()))
        if works:
            print("WorkTypes:  " + ", ".join(f"{k}={v}" for k, v in works.items()))
    else:
        print("Score: (no verifier/reward.json found)")

    # Channel & audit telemetry
    if bridge or audit:
        telemetry_src = bridge if bridge else audit
        ch_usage = telemetry_src.get("channel_usage") or {}
        wall = telemetry_src.get("wall_time_sec")
        wall_str = f"{wall:.1f}s ({wall/60:.1f}m)" if isinstance(wall, (int, float)) else "n/a"
        imp_ok = telemetry_src.get("import_success_count", 0)
        imp_blk = telemetry_src.get("import_blocked_count", 0)
        kill_items = {k: v for k, v in sorted(telemetry_src.items()) if k.startswith("forced_") and k.endswith("_kill")}
        kill_str = ", ".join(f"{k}={v}" for k, v in kill_items.items()) if kill_items else "0"
        print(
            f"Telemetry: wall={wall_str} | blocked={telemetry_src.get('blocked_attempt_count', 0)} "
            f"| import_ok={imp_ok} | import_blocked={imp_blk} | kills=({kill_str}) | channels={ch_usage}"
        )
        viols = audit.get("violations") or bridge.get("violations") or []
        if viols:
            print(f"Violations ({len(viols)}):")
            for v in viols[:5]:
                print(f"  - {v.get('file', '?')}: {v.get('reason', '?')}")
        blocked = telemetry_src.get("blocked_attempts") or []
        if blocked:
            print(f"Blocked Attempts ({len(blocked)}, showing up to 5):")
            for b in blocked[:5]:
                print(f"  - {b}")

    # Failed / DAG-locked / partial-continuous checks breakdown
    checks = checks_doc.get("checks") or []
    failed = [
        c for c in checks
        if not c.get("effective_passed", c.get("passed", False))
        or (c.get("is_continuous") and float(c.get("effective_score", 0.0)) < 0.999)
    ]
    if failed:
        print(f"Failed/Partial Checks ({len(failed)}/{len(checks)}, showing up to {max_fails}):")
        for c in failed[:max_fails]:
            cats = ",".join(c.get("categories") or [])
            msg = (c.get("lock_reason") if c.get("dependency_locked") else None) or (c.get("message") or "")
            msg = msg.replace("\n", " ").strip()[:180]
            tags = []
            if c.get("dependency_locked") or (c.get("gated_by_runtime") and c.get("passed")):
                tags.append("LOCKED")
            if c.get("is_continuous"):
                tags.append(f"score={float(c.get('raw_score', 0.0)):.2f}->{float(c.get('effective_score', 0.0)):.2f}")
            tag_str = f" [{' '.join(tags)}]" if tags else ""
            print(f"  - [{c.get('suite')}] {c.get('name')}{tag_str} ({cats})")
            if msg:
                print(f"      {msg}")
    elif checks:
        print(f"Failed/Partial Checks: 0/{len(checks)} (ALL PASSED)")

    if traj:
        print(
            f"Trajectory Tools: {traj['tool_counts']} | error_obs={traj['error_observations']} "
            f"| top_shell={traj['top_shell_bins']}"
        )


def main() -> int:
    parser = argparse.ArgumentParser(description="Summarize Hybrid CUA Harbor trial(s) & ATIF trajectories.")
    parser.add_argument("path", help="Path to a Harbor trial dir or a parent job dir under jobs/")
    parser.add_argument("--max-fails", type=int, default=12, help="Max failed checks printed per trial (default: 12)")
    args = parser.parse_args()

    target = pathlib.Path(args.path)
    if not target.exists():
        print(f"ERROR: path not found: {target}", file=sys.stderr)
        return 2

    trials = _discover_trials(target)
    if not trials:
        print(f"ERROR: no Harbor trial directories found under {target}", file=sys.stderr)
        return 1

    for t in trials:
        _summarize_trial(t, max_fails=args.max_fails)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
