---
name: hybrid-cua-distill
description: >-
  从已验证成功的 Hybrid CUA Benchmark 任务或真实评测实践中，按第一性原理提炼准确、精简、跨领域复用的方法论增量，
  用于无冗余地升级 hybrid-cua-bench 通用插件内核；同时严格界定普适规律、可覆写默认方案与项目局部经验的分层边界。
  Use when distilling reusable first-principles methodology from a successful benchmark task to upgrade hybrid-cua-bench, deciding whether a lesson belongs in core vs .hybrid-cua/, or refactoring bloated plugin rules.
---

# Hybrid CUA 成功任务方法论提炼与插件升级（`v2.0.0`）

本 Skill 与 `hybrid-cua-adapt` 构成双向演进闭环：
- **`hybrid-cua-adapt`（内核 ↓ 项目）**：冻结内核，向下生成 `.hybrid-cua/` 适配具体项目与任务；
- **`hybrid-cua-distill`（成功任务 ↑ 内核）**：从**已验证成功的真实任务**中提炼第一性原理，向上反哺升级 `hybrid-cua-bench` 内核，同时严防插件膨胀与单项目特例污染。

---

## 1. 准入前提（先有实证，再谈抽象）

只有满足以下条件之一的实践，才允许作为提炼源进入本流程（拒绝仅凭想象把“听起来合理”的规则塞进插件）：
1. **完整验证过的成功任务**：已通过交付门控（Baseline `0.0`、Oracle 隔离零方差 `1.0`、突变体标定或真实模型 Harbor 轨迹检验）；
2. **经过真实排障闭环的工程机制**：有明确对比证据表明该机制修复了真实的假阳性放水、假阴性误杀、环境摩擦或区分度瓶颈。

---

## 2. 第一性原理 4 步提炼协议

### 第 1 步：采集实物证据（看工程实物，不摘口号）
通读目标成功任务的 `instruction.md`、`task.toml`、`environment/`、`solution/`、`tests/`、`rubrics/`、真实轨迹（`jobs/`）及 `.hybrid-cua/learnings.md`，梳理出两类具体事实：
- **关键有效设计**：真正决定任务难度、防作弊可信度、复现稳定性或评测区分度的做法；
- **已修复的失效根因**：开发或试跑中暴露的典型陷阱、误杀或漏洞及其根治方案。

### 第 2 步：剥壳归因（去具体工具 → 抽底层不变量）
对每条候选经验连续做三项第一性原理检验：
1. **底层问题是什么？** 它解决的是哪类本质矛盾（信息泄露 vs 契约完备、防伪召回 vs 等价实现包容、离线确定性、纵向深度 vs 横向堆砌、还是视觉/物理闭环）？
2. **剥离具体软件与领域外壳后是否仍成立？** 把具体引擎名、文件后缀、业务名词替换为另一套 Hybrid CUA 工具链，原理若仍成立才具备进入通用内核的资格。
3. **属于硬不变量，还是可覆写的默认方案？**
   - 任何任务违背都会破坏评测有效性（如 Separate Verifier、禁止显式 Bug 清单、Baseline `0` / Oracle `1`）→ **硬不变量**；
   - 在一类常见任务上最优，但不同形态任务需要微调（如单体 3D 资产转台视频运镜与分辨率、默认步数下限）→ **显式标为「默认方案，可通过 `.hybrid-cua/overrides/` 或 `authoring/override.md` 覆写」**，绝不写死成一刀切禁令。

### 第 3 步：分层归位（严防单项目特例污染内核）

| 提炼结论属性 | 唯一正确落点 | 反模式（严禁） |
| :--- | :--- | :--- |
| 跨领域普适的硬不变量或可覆写默认方案 | **升级 `.agents/plugins/hybrid-cua-bench/` 内核**（对应 Skill / `AGENTS.md` / 通用脚本） | 把项目名、具体路径、私有脚本名带进内核 |
| 仅适用于当前 Benchmark 技术栈/领域的规则 | **写入 `.hybrid-cua/profile.toml` 或 `.hybrid-cua/overrides/<skill>.md`** | 把单引擎/单领域细则硬塞进通用插件 |
| 单道任务特例或尚未跨任务复现的排障记录 | **写入 `tasks/<task>/authoring/override.md` 或 `.hybrid-cua/learnings.md`** | 见一次坑就往全局红线追加一条补丁 |

### 第 4 步：最小增量写入与「一增一减」防膨胀
- **单一归属点**：每条新方法论只写入职责最匹配的 1 个 Skill；仅当构成跨阶段硬红线或关键默认基线时，才在 `rules/AGENTS.md` 同步压缩为 1 句索引，**严禁在多个 Skill 中重复粘贴**；
- **合并优于追加**：修改对应章节时通读上下文，优先用 1 条更本质的原理合并替代多条零散旧表述，保持文本密度稳定，禁止只在文末不断堆条目；
- **能固化为确定性检查的优先进脚本**：若新原则可自动校验（如 `lint_instruction.py` 规则、`verify_task.sh` 门控、`summarize_trial.py` 遥测字段），在保持向后兼容与零外部依赖前提下同步更新脚本。

---

## 3. 插件升级前 5 道质量门控

完成插件修改后，逐项核验全通方可提交发布：
1. **实证可溯源**：每条新增内容都能对应到已验证成功任务的真实机制或失效复盘；
2. **零项目/领域残留**：全目录扫描原项目名、具体私有仓库/软件强绑定词与本地路径，确认 **0 泄漏**；
3. **默认与硬红线边界清晰**：任务相关性强的参数均已明确标注为默认项并支持 `.hybrid-cua/` 覆写；
4. **精简零冗余**：无跨文件复制粘贴、无空洞套话，改动幅度最小且主干清晰；
5. **清单与脚本自检**：如有 Skill 或脚本增改，已同步 `plugin.json`（含 `.claude-plugin/`、`.codex-plugin/`）、`README.md` 与 `rules/AGENTS.md`，并跑通 JSON 校验、`py_compile`、`bash -n` 及端到端冒烟测试。
