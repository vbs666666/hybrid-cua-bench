---
name: hybrid-cua-operator
description: >-
  Hybrid CUA 多软件工具链的合规操作、无头排障、确定性幂等 Oracle（solution/solve.sh）构建与隔离人工核验闭环方法论。
  涵盖多通道选择（CLI / 结构化 API / 无头批处理 / GUI 视觉与交互核验）、常见无头阻塞排障模式、
  合规三段式 solve.sh 写法与 refresh_sandbox.sh 隔离核验闭环。
  Use when operating multi-software Hybrid CUA toolchains, authoring compliant deterministic oracles (solution/solve.sh), debugging headless execution issues, or refreshing isolated verification sandboxes.
---

# Hybrid CUA 工具合规操作与确定性 Oracle 构建方法论（`v2.0.0`）

> **微调叠加约定**：执行前若存在 `.hybrid-cua/profile.toml`、`.hybrid-cua/overrides/hybrid-cua-operator.md`、`.hybrid-cua/learnings.md` 或 `tasks/<task>/authoring/override.md`，按**任务覆写 > 项目覆写 > Profile > 本通用内核**叠加生效。

本 Skill 专注 **“如何合规驱动多款专业软件与目标引擎、编写零方差确定性 Oracle（`solution/solve.sh`），以及通过隔离核验闭环验证真实运行效果与画面”**。

**内置脚本**：
- [scripts/refresh_sandbox.sh](./scripts/refresh_sandbox.sh) — 重置隔离核验工作区并应用 `solution/solve.sh`

---

## 1. 多通道操作选择与合规红线

| 使用场景 | 推荐通道 | 合规边界 |
| :--- | :--- | :--- |
| 脚本化开发、配置与诊断 | 软件原生 CLI / Python API | 显式绑定工作区环境变量（如 `$PROJECT_PATH`），优先使用非交互与结构化输出参数（如 `--non-interactive`、`--json`）。 |
| 结构化场景/状态查询与变更 | 官方 API / MCP 工具 | 严格遵守通道白名单裁剪，禁用绕过沙箱或序列化边界的越权命令。 |
| 无头确定性 Oracle（`solve.sh`） | 上游离线 CLI → 受控产物落盘 → 目标系统批处理装配 | 100% 离线、无交互弹窗、单次与多次重复运行结果零方差一致。 |
| 视觉、空间与交互核验 | GUI 交互 / 离屏多视角渲染 + 隔离实测 | 捕获穿模、初始穿透、光照/材质异常、传感器遮挡、UI 多分辨率重叠与物理卡顿等纯文本难以察觉的问题。 |

**不可逾越的写入与隔离红线（违规触发 `channel_violation = 1` → 总分清零）**：
- 严格遵守任务定义的读写与工具边界：不篡改 `:ro` 目录与受保护基线，对规定须经官方软件 API/CLI/GUI 变更的序列化/二进制资产绝不暴力直改；
- 跨软件流严格单向：`$SOURCE_ASSETS_PATH`（`:ro`）→ `$PIPELINE_SCRIPTS_PATH` → `$ARTIFACTS_PATH/<stage>` → 受控导入/集成至 `$PROJECT_PATH`；
- 严禁在交付代码中植入沙箱逃逸、未授权子进程/网络调用或篡改物理红线的作弊逻辑；交付前必须清理临时构建脚本并确保零残留自动执行钩子。

---

## 2. 无头多软件执行与典型阻塞排障模式

构建跨软件离线工作流与 Oracle 时，优先按以下模式定位并消除非任务摩擦：

| 典型故障现象 | 常见根因 | 标准排障与固化动作 |
| :--- | :--- | :--- |
| **启动报错 / 加载失败** | 语法错误、缺失离线依赖、版本不匹配或引用断链 | 先在离线环境跑构建/解析预检并输出完整 stderr 日志至 `/tmp/`，锁定依赖版本后再继续下游装配。 |
| **离屏渲染黑屏 / GL 崩溃** | 全局 `MESA_GL_VERSION_OVERRIDE` 冲突、缺 `Xvfb` 或 EGL/OSMesa 配置错配 | 将冲突性 GL/Qt 环境变量隔离封装在单软件 wrapper 内，显式区分需要 `Xvfb` 与纯 EGL/OSMesa 的工具。 |
| **进程挂死 / 无限等待** | GUI 模态弹窗、交互式确认提示或后台守护进程未退出 | 强制传递非交互/批处理参数（如 `-b`、`--non-interactive`、`--quit`），并对单步命令加显式超时与退出码检查。 |
| **并发锁冲突 / 工程损坏** | 同一工作区被多个进程同时写入或残留过期锁文件 | 单工作区状态变更必须串行化；退出前可靠关闭后台进程并清理锁文件。 |
| **脚本返回 0 但产物未落盘** | 静默吞错、未触发显式保存/导出、或输出路径写错到临时目录 | Python/Shell 严禁吞异常（`set -euo pipefail`、`--python-exit-code 1`），每步导出后立即做非空文件与格式断言。 |

---

## 3. 合规三段式确定性 Oracle（`solution/solve.sh`）

Oracle 必须与被测 Agent 处于**完全相同的离线合规边界内**，推荐采用清晰的三段式幂等结构：

1. **阶段 0（上游多软件资产生产与受控集成，多软件任务适用）**：
   - 离线无头调用上游工具链（如参数化 CAD、3D 网格/碰撞体处理、2D 图集工具），产物严格落盘 `$ARTIFACTS_PATH/<stage>` 并逐个做非空与基本合法性断言；
   - 通过任务规定的受控导入通道（或一次性批处理同步）将正式产出物集成到目标工作区，减少无谓的重复重载。
2. **阶段 1（代码与配置部署及外科手术补丁）**：
   - 仅部署或补丁允许直接修改的源码与配置文件；每处补丁使用幂等锚点校验（重复运行不报错、不重复插入）。
3. **阶段 2（目标引擎/软件批处理装配与清理）**：
   - 若需要借助目标软件 API 执行装配、烘焙、编译或标定，将临时构建脚本置于受控临时位置，并注册 **`trap cleanup EXIT`** 保证无论成败都彻底删除临时脚本与中间文件，确保交付态零卫生残留；
   - 将详细执行日志输出到 `/tmp/`（不污染 `$PROJECT_PATH`），并显式触发持久化落盘。

### 健壮 Oracle 编写习惯
- **严格幂等与零方差**：连续运行两次及隔离运行三次（如 `verify_task.sh --oracle-runs 3`）不得产生重复节点/实体/配置项，所有验证指标必须稳定 `1.0`；
- **原版基线资产隔离**：扩展或改造时优先克隆新建目标资产/配置，绝不无意覆写受回归保护的既有基线资产；
- **显式持久化与自检**：每阶段结束后显式保存工程/场景/模型，并在 `solve.sh` 末尾核查核心交付路径全部存在且非空。

---

## 4. 隔离人工核验闭环（严禁污染 `environment/project/`）

永远不要直接在 `environment/project/` 或 `base_projects/` 上试跑 Oracle 或手工调试；统一使用隔离副本：

```bash
bash .agents/plugins/hybrid-cua-bench/skills/hybrid-cua-operator/scripts/refresh_sandbox.sh \
  tasks/<task-name> \
  sandbox/<task-name>
```

在隔离目录 `sandbox/<task-name>` 中打开目标软件/仿真环境执行 5 分钟端到端实测核验：
1. **视觉、几何与界面**：检查默认与边界状态、多视角几何轮廓/配色/光照、传感器视场无自遮挡、多分辨率 UI 可读且零重叠；
2. **物理、动力学与扰动稳定性**：检查初始接触无穿透/爆炸、载荷/外力/边界工况下动作与响应稳定自然、无卡死或数值发散；
3. **端到端闭环与重置恢复**：完整走通“初始化/启动 → 核心交互/控制执行 → 状态判定/结算 → 重置复跑”全流程，确认音频/进程/状态无残留泄漏；
4. **同步回写**：实测发现的体验、物理或逻辑缺陷同步修回 `solution/`、`tests/` 与 `rubrics/<task>.md`；仅当非显性外部契约变化时，才按 `hybrid-cua-instruction-design` 调整 `instruction.md`。
