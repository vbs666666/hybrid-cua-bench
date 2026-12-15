# Hybrid CUA Benchmark Authoring Kit (`v2.0.0`)

面向 **Hybrid CUA（GUI + CLI 混合交互、多软件协同工程与仿真工作流）** 的通用基准研发方法论插件（适配 Harbor `0.28+` `schema_version = "1.4"` 与分层容器沙箱）。被测 Agent 在 Harbor 沙箱内永远不会看到本插件。

## 插件架构（1 份核心红线 + 6 个生命周期 Skill + 2 个双向演进 Skill）

本插件作为冻结的通用第一性原理内核，向下通过 `hybrid-cua-adapt` 配合目标仓库内的 `.hybrid-cua/`（`profile.toml` + 局部 `overrides/` + `learnings.md`）与单任务 `tasks/<task>/authoring/override.md` 完成微调，向上通过 `hybrid-cua-distill` 从已验证成功的任务中提炼精简普适规律反哺升级内核。

```text
.agents/plugins/hybrid-cua-bench/
├── rules/AGENTS.md                                    # 常驻精简硬红线（含四层覆写优先级约定）
└── skills/
    ├── hybrid-cua-adapt/                              # 0. 内核 ↓ 项目：项目/任务微调适配与 learnings 沉淀
    │   └── SKILL.md
    ├── hybrid-cua-task-synthesis/                     # 1. 选源筛选、纵向深度合成、自然可发现缺陷与多软件分工
    │   ├── SKILL.md
    │   └── scripts/screen_candidate_project.sh
    ├── hybrid-cua-instruction-design/                 # 2. instruction.md 编写边界、去领域知识/去 Bug 清单与审计
    │   ├── SKILL.md
    │   └── scripts/lint_instruction.py
    ├── hybrid-cua-environment-design/                 # 3. Docker 分层镜像、断网离线、退出冻结、7 层防作弊与多通道消融
    │   └── SKILL.md
    ├── hybrid-cua-verifier-design/                    # 4. 高可信多阶段 Verifier、防空壳门控、突变体标定与 6 门控
    │   ├── SKILL.md
    │   └── scripts/verify_task.sh
    ├── hybrid-cua-trajectory-analysis/                # 5. 评测后四维轨迹取证、有效性审计与轨迹驱动纵向加难升级
    │   ├── SKILL.md
    │   └── scripts/summarize_trial.py
    ├── hybrid-cua-operator/                           # 6. 多通道合规操作、三段式确定性 Oracle 构建与隔离核验
    │   ├── SKILL.md
    │   └── scripts/refresh_sandbox.sh
    └── hybrid-cua-distill/                            # 7. 成功任务 ↑ 内核：第一性原理提炼与插件无冗余升级
        └── SKILL.md
```

## 全生命周期协作闭环

0. **项目与任务适配**（`hybrid-cua-adapt`）→ 在目标仓库生成/微调 `.hybrid-cua/profile.toml` 与局部 `overrides/`，不改动插件内核；
1. **选源与合成**（`hybrid-cua-task-synthesis`）→ 筛选真实可运行工程/场景、确定纵向主环与 Tier 1 自然可发现缺陷；
2. **题面设计**（`hybrid-cua-instruction-design`）→ 只披露非显性外部契约并通过 `lint_instruction.py --strict`；
3. **环境与防作弊**（`hybrid-cua-environment-design`）→ 拼装单软件分层 `Dockerfile`、配置断网离线、退出冻结与 `task.toml`；
4. **Oracle 与隔离实测**（`hybrid-cua-operator`）→ 编写合规幂等 `solve.sh` 并通过隔离副本做端到端交互/运行态核验；
5. **高可信验收**（`hybrid-cua-verifier-design`）→ 构建不变量/多扰动/防作弊 Verifier、做 Mutant Calibration 并跑通 `verify_task.sh` 6 门控；
6. **轨迹分析与升级**（`hybrid-cua-trajectory-analysis`）→ 跑真实模型 Harbor Trial，结合 `summarize_trial.py` 四维审计假阴/假阳/摩擦/区分度，反向修正评测并纵向升级难度；
7. **方法论反哺**（`hybrid-cua-distill`）→ 从已验证成功的任务中按第一性原理提炼精简普适规律，无冗余升级通用插件内核。

## 安装与加载方式

在任意 Hybrid CUA Benchmark 仓库中将其接入为只读通用内核（推荐 submodule 便于无损升级，再用 `hybrid-cua-adapt` 生成本仓库的 `.hybrid-cua/` 微调层）：

```bash
git submodule add https://github.com/vbs666666/hybrid-cua-bench.git .agents/plugins/hybrid-cua-bench
```

- **Antigravity (AGY)**：自动从 `.agents/plugins/hybrid-cua-bench/plugin.json` 发现加载。
- **Claude Code**：`claude --plugin-dir .agents/plugins/hybrid-cua-bench`。
- **Codex CLI**：通过 `.codex-plugin/plugin.json` 打包加载 `./skills/`。
