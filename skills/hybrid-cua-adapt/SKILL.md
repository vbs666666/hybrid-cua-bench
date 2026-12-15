---
name: hybrid-cua-adapt
description: >-
  将通用 hybrid-cua-bench 第一性原理插件无损适配到具体项目或单道任务的方法论 Skill。
  通过仓库内的 .hybrid-cua/profile.toml、局部 overrides/<skill>.md、learnings.md 与任务级 authoring/override.md，
  在不修改通用插件本体的前提下完成领域参数配置、规则覆写与轨迹经验沉淀。
  Use when onboarding a new Hybrid CUA benchmark repo, tuning rules/thresholds for a specific domain or task, or recording project learnings from evaluations.
---

# Hybrid CUA 项目与任务微调指南（`v2.0.0`）

本 Skill 负责 **“冻结通用插件内核，通过声明式配置与分层覆写适配任意具体项目或单道任务”**，避免为每个新 Benchmark Fork 或改写插件本体。

---

## 1. 四层优先级叠加模型（高优先级覆写低优先级）

所有 `hybrid-cua-*` Skill 与脚本按以下确定性优先级解析规则（越靠前越具体）：

1. **任务级覆写（最高）**：`tasks/<task-name>/authoring/override.md`（仅作用于单道任务；`authoring/` 严禁挂载进 Agent 容器）
2. **项目级 Skill 覆写**：`.hybrid-cua/overrides/<skill-name>.md`（仅写与通用内核不同的领域细则，不复制未改动内容）
3. **项目级声明式配置**：`.hybrid-cua/profile.toml`（软件栈、目录与读写边界、评分轨道、门控参数与 Lint 规则，Skill 与脚本共同读取）
4. **通用插件内核（默认）**：`.agents/plugins/hybrid-cua-bench/`（只读第一性原理底座，升级插件时直接覆盖而不丢本地微调）

另在 `.hybrid-cua/learnings.md` 持续沉淀本项目评测与构建踩坑，供后续造题与排障优先参考。**注意：`.hybrid-cua/` 属于作者侧元数据，严禁打包或挂载进被测 Agent 沙箱。**

---

## 2. `.hybrid-cua/profile.toml` 最小结构约定

`lint_instruction.py` 与 `verify_task.sh` 会自动向上查找 `.hybrid-cua/profile.toml`（也支持 `--profile <path>` 显式指定）；缺省时完全退回通用默认行为。

```toml
schema_version = "1.0"

[project]
name = "My-Hybrid-CUA-Bench"
deliverable_dir = "/workspace/project"
env_vars = ["$PROJECT_PATH", "$SOURCE_ASSETS_PATH", "$ARTIFACTS_PATH"]
toolchains = ["FreeCAD", "Blender", "TargetEngine"]
interaction_modes = ["cli", "cli+offscreen_render", "gui", "gui+cli"]

[boundaries]
direct_edit_allowed = ["Source/config formats editable directly via CLI/text"]
protected_or_tool_mediated = ["Immutable/engine-mediated boundaries & physical invariants"]

[verify]
oracle_runs = 1                   # 设为 3 可在 Gate 2 自动执行 3 次隔离零方差复测
min_estimated_agent_steps = 200   # 设为 0 可关闭步数下限门控
require_strict_pass_txt = false   # 设为 true 时同步校验 reward.txt (Baseline=0 / Oracle=1)
require_rubric_doc = true         # 是否强制要求 rubrics/<task>.md

[lint]
warn_word_equiv = 900
max_prose_line_width = 460
warn_prose_line_width = 300
repeat_asset_warn_threshold = 4

# 可选：追加项目专属禁止项（ERROR）或提示项（WARN）
# [[lint.extra_forbidden_patterns]]
# pattern = "..."
# rule = "project-custom-rule"
# message = "..."
#
# [[lint.extra_warn_patterns]]
# pattern = "..."
# rule = "project-custom-warn"
# message = "..."
```

---

## 3. 两种标准使用流程

### 3.1 新项目初始化适配（首次接入仓库）
1. 阅读仓库方案文档、目录结构与现有脚本，识别软件栈、交付契约、读写/防作弊边界、评分轨道与 CI 门控要求；
2. 生成精简的 `.hybrid-cua/profile.toml`（只填与默认不同的实际事实，不臆造未定参数）；
3. 仅针对存在显著领域差异的环节创建 `.hybrid-cua/overrides/<skill-name>.md`（通常只需 1–2 份，如 `hybrid-cua-verifier-design.md`、`hybrid-cua-environment-design.md`），其余环节直接继承通用内核；
4. 初始化 `.hybrid-cua/learnings.md`，并确认 `.dockerignore` / 容器挂载排除 `.hybrid-cua/` 与 `authoring/`。

### 3.2 按任务或轨迹迭代微调
- **调全局阈值/词表/复测次数** → 修改 `.hybrid-cua/profile.toml`；
- **调某环节项目专属规范** → 更新 `.hybrid-cua/overrides/<skill-name>.md`；
- **调单道特例任务边界** → 仅在 `tasks/<task>/authoring/override.md` 记录，不污染全局；
- **沉淀真实评测踩坑** → 追加一条带事实依据与解决动作的条目到 `.hybrid-cua/learnings.md`；
- **仅当发现跨领域普适规律时**，才反向回馈修改 `.agents/plugins/hybrid-cua-bench/` 通用内核。
