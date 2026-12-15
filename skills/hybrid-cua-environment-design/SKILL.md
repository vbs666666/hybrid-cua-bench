---
name: hybrid-cua-environment-design
description: >-
  Hybrid CUA 评测环境、Docker 单软件分层镜像、断网离线隔离、阶段退出冻结、7 层纵深防作弊机制、
  多通道消融（CLI / CLI+离屏看图 / GUI / GUI+CLI）与 task.toml 环境契约的第一性原理方法论。
  Use when designing or auditing Dockerfiles, offline/no-network sandboxing, anti-cheat boundaries, channel policies, task.toml environment config, or standalone task packaging.
---

# Hybrid CUA 评测环境与防作弊架构方法论（`v2.0.0`）

> **微调叠加约定**：执行前若存在 `.hybrid-cua/profile.toml`、`.hybrid-cua/overrides/hybrid-cua-environment-design.md`、`.hybrid-cua/learnings.md` 或 `tasks/<task>/authoring/override.md`，按**任务覆写 > 项目覆写 > Profile > 本通用内核**叠加生效。

本 Skill 沉淀 Hybrid CUA 评测环境的通用工程架构：**单软件分层容器镜像（零重复下载 + 同容器共存）+ 内核级断网与退出冻结 + 7 层纵深防作弊闭环 + 可控多通道消融**。

---

## 1. Docker 单软件分层镜像体系（零重复下载 + 同容器共存）

### 1.1 分层 DAG 与任务按需拼装（统一 `:v1` Tag）
每个重型工业/专业软件只构建并下载一次，各任务容器通过 `FROM` 与 `COPY --from` 拼装本任务真正需要的软件层，绝不在每个任务里重复 `apt`/`conda`/`pip` 下载：

| 镜像层 | 典型 Dockerfile | 职责与核心内容 |
| :--- | :--- | :--- |
| **Layer 0：Agent 底座** | `docker/agent.Dockerfile` (`bench-agent-base:v1`) | 锁定 digest 的基础系统（如 `ubuntu:24.04`）+ 预装 Agent Harness（构建期断言离线版本输出非空）+ 基础科学计算/图像处理运行库 + `ffmpeg`（供离线 Agent 按需解析参考视频帧）+ 非 root `agent`（uid `1001`）+ 必要的跨界薄垫片。 |
| **Layer 1：无头 GUI & 离屏渲染底座** | `docker/agent-gui.Dockerfile` (`bench-agent-gui:v1`) | `FROM bench-agent-base:v1` + 懒启动 `Xvfb` / `noVNC` + 轻量窗口管理器（如 `openbox`）+ GUI 控制与截图工具（`xdotool` / `scrot`）+ Mesa `llvmpipe` / OSMesa / EGL 离屏渲染底座。**避免设置全局冲突性图形环境变量**（如全局 `MESA_GL_VERSION_OVERRIDE`），防止破坏高版本 OpenGL 软件。 |
| **资产/软件层：`pkg-<tool>`** | `docker/pkg-<tool>.Dockerfile` (`bench-pkg-<tool>:v1`) | 将带特定运行库/图形版本依赖的重型软件（如 FreeCAD、Blender、物理引擎、ROS 2 等）安装于自包含前缀，并用局部 wrapper 封装该软件专属环境变量（如 `MESA_GL_VERSION_OVERRIDE=3.3`、`QT_X11_NO_MITSHM=1`、`QT_QPA_PLATFORM=xcb`），确保多款工业软件同容器零冲突共存。 |
| **任务单容器镜像** | `tasks/<task>/environment/Dockerfile` | 按任务需求通过 `FROM` 与 `COPY --from` 组合所需软件层，不塞入无关大软件。 |
| **独立 Verifier 底座** | `docker/verifier-base.Dockerfile` | 仅装验收所需的仿真/几何引擎 + 共享 `docker/verifier/` 验证内核 + 版本与哈希锁定的离线视觉/分析骨干模型；各任务 `tests/Dockerfile` 直接 `FROM`，独立任务导出默认剥离大权重并支持按需打包。 |

### 1.2 构建与跨架构安全守则
- **`.dockerignore` 强制校验**：`tasks/<task>/environment/.dockerignore` **必须排除运行时 bind-mount 的 `project/` 与 `source_assets/`**（严禁打进镜像构建上下文），并以自动化脚本持续检查所有任务 Dockerfile 与 `.dockerignore` 一致性。
- **跨架构离线导出不污染本机 `:v1`**：交叉构建不同架构镜像（如在 arm64 上构建 `linux/amd64`）时，使用隔离临时 tag 构建并导出带架构后缀的离线包（内含干净 `:v1` RepoTag），绝不静默覆盖本机原生 `:v1` 镜像。

---

## 2. 运行时拓扑与通信边界

按目标软件是否可完全容器化，支持两类同构隔离拓扑：

| 维度 | 纯 Linux 容器模式（CI / 服务器集群首选） | 混合宿主机桥接模式（目标软件需宿主机原生/特殊 GPU 时） |
| :--- | :--- | :--- |
| **Agent + 工具容器** | 任务单容器（非 root `agent` uid `1001`，`--init`，适当 `--shm-size` 与 CPU/内存限额） | 同左（保持完全同构的任务容器） |
| **目标引擎 / 应用后端** | 同容器内运行或独立 `--network none` Sidecar 容器（离线依赖/只读许可） | 宿主机原生进程，仅暴露认证代理后的最小受控接口 |
| **跨边界通信（如启用）** | 优先 Unix Domain Socket + 256-bit Bearer Token（绕开宿主机防火墙） | 宿主机回环受控端口 + 256-bit Bearer Token |
| **Separate Verifier** | Harbor `DockerEnvironment` 构建 `tests/Dockerfile`（`network_mode = "no-network"`） | 同构独立离线验证环境（禁止共享 Agent  writable 状态） |

---

## 3. 断网、离线固化与阶段退出冻结

1. **三层离线保障（零隐式联网依赖）**：
   - **Agent Harness 镜像预装**：所有 CLI/Agent 运行时在 Layer 0 构建期预装，Trial 启动期零公网拉包；
   - **软件依赖与资产离线固化**：只读挂载预热的离线依赖缓存、包仓库与必要只读许可文件；
   - **Agent 容器内核级 `--internal` 断网 + 双网卡白名单 Gateway**：Agent 容器仅接入每 Trial 独立创建的 `docker network create --internal` 网络（无默认公网路由、无公网 DNS、无宿主机直连暴露）；单文件双网卡 Gateway 复用已有镜像（零额外镜像、零 `NET_ADMIN`），经回环控制口动态切换策略——`no-network` 一律 `403`，`allowlist` 仅放行 Harbor 下发的 LLM 推理端点域名（HTTPS `CONNECT`）并阻断宿主机/回环/链路本地 SSRF；
   - **执行侧与 Verifier 硬断网**：独立执行 Sidecar 与 Separate Verifier 均强制原生 `--network none`；`task.toml` 中 `[agent]`、`[environment]`、`[verifier]` 统一声明 `network_mode = "no-network"`。
2. **Agent 阶段退出硬冻结**：
   - 当 Harbor 结束 Agent 阶段切回 `no-network` 时，环境适配器立即执行两步冻结：
     1. 关闭一切外部桥接/代理入口（拒收任何迟到请求并累计 `rejected_after_close_count`）；
     2. 以 `root` 在容器内执行 `pkill -TERM -u agent` → 短暂等待 → `pkill -KILL -u agent`，彻底清缴 Agent 遗留后台守护进程，防止其在产物采集期间异步篡改文件，同时保持容器主进程存活以便 Harbor 正常导出 `/logs`。

---

## 4. 7 层纵深防作弊与通道合规机制

在拥有终端与图形权限的 Hybrid CUA 长程任务中，仅靠“在提示词里写一句禁止作弊”完全无效；必须将红线落实为 **OS 权限 + 受控边界 + 哈希闭环 + 静态/运行态审计 + 独立验收**：

1. **防线 1 — OS 权限与目录挂载隔离**：
   - 容器进程强制以非 root `agent`（uid `1001`）运行，显式区分每个挂载目录的读写边界：
     - 工作项目区（`:rw`，受变更/完整性守卫）
     - 参考素材、只读基线依赖与不可变配置（**内核 `:ro`**）
     - 宿主机/构建内部目录完全不暴露给容器；
     - 脚本区（`:rw`）、跨阶段产物区（`:rw`，与工作区物理隔离）、临时预览/截图区（`:rw`，严禁冒充正式交付物）。
2. **防线 2 — 受控变更边界与完整性守卫**：
   - 明确界定哪些文件允许直接文本编辑、哪些受保护/序列化/二进制资产必须通过官方软件 API/CLI/GUI 变更或严禁篡改；
   - 借助双目录白名单同步或预期 SHA-256 清单核验，发现越权改动立即 **拦截/回滚并记录 `blocked_attempts`**，或在终态审计中判定违约。
3. **防线 3 — 认证代理、并发互斥与危险接口裁剪（启用外部桥接/MCP 时）**：
   - 每 Trial 生成独立 256-bit Bearer Token，关键状态变更经单工作区锁串行化防止并发损坏工程；
   - CLI 与 MCP 双端硬封禁绕过沙箱或序列化边界的危险接口。
4. **防线 4 — 跨阶段产物受控流转与哈希溯源**：
   - 上游软件产出的正式中间资产必须落盘 `$ARTIFACTS_PATH/<stage>` 常规非符号链接文件，禁止从临时预览区掉包导入，并在清单中固化 SHA-256 哈希链。
5. **防线 5 — 交付物口径唯一真值（SSOT）与终态双重核验**：
   - 最终交付物的判定口径（后缀与子目录特例）必须在 **采集端、宿主机后检端、Verifier 审计端三处严格共享同一套判定逻辑**，并用端到端集成测试守卫；
   - Trial 导出前固化全量交付物 SHA-256 快照至审计文件，在 Separate Verifier 与终态复核两阶段双重验证，任一缺失、符号链接或哈希不匹配即强制判违约并清零总分。
6. **防线 6 — 语义完备的静态代码/配置审计与钩子卫生**：
   - 在运行期与终态双端扫描禁用的越权调用（如未授权子进程/逃逸写文件/硬编码绕过引擎逻辑）及物理红线篡改；剥离注释与纯字符串字面量以防误杀日志文案的同时，**必须完整保留可执行嵌入式表达式语义**（如插值字符串/模板表达式），防止借语法壳绕过静态审计；
   - 相对基线哈希仅扫描新增或修改文件，检测残留自动执行钩子/启动脚本作为卫生遥测，并在交付门控中强制零残留。
7. **防线 7 — Separate Verifier 隔离与禁用载荷自执行**：
   - `verifier.environment_mode = "separate"`，Harbor 仅向 Verifier 移交 `[[artifacts]]` 声明的交付目录（排除临时构建缓存与临时文件），**严禁把参考真值目录或临时预览目录传给 Verifier**；
   - 禁止容器与宿主机双向污染 `/logs/verifier`；
   - Verifier 加载 Agent 交付的外部工程文件时强制禁用内嵌脚本自执行（例如 `blender -b --factory-startup --disable-autoexec`），阻断恶意载荷执行。

---

## 5. 多通道消融、`extra_instructions` 解耦与 `task.toml` 契约

1. **可控多通道消融（固定基座模型与预算对比交互模态）**：
   - 支持按全局或按软件维度控制交互模态，例如严格对比 **`纯命令行`、`命令行+离屏看图`、`纯 GUI`、`GUI+命令行`** 四类通道配置（`allowed_channels`、`gui_mode = full | screenshot | disabled`）；
   - 在审计遥测（`audit.json` / `bridge_audit.json`）中自动记录各通道调用次数、拦截次数、强杀次数、墙钟耗时与防死循环早停信号（仅在无后台编译/仿真进程且连续重复无效动作时触发早停，避免误杀长耗时编译与前向仿真）。
2. **`extra_instructions` 与题面彻底解耦**：
   - 所有容器目录语义、工具垫片说明、当前开放通道、禁改文件边界与清理提醒，统一通过 `eval/*.yaml` 或运行脚本的 `extra_instructions` 动态注入，**绝不写入 `tasks/<task>/instruction.md`**。
3. **`task.toml`（Harbor `schema_version = "1.4"`）配置清单**：
   - `[[artifacts]]`：采集 `/workspace/project`（排除构建缓存与临时文件），多阶段流水线时追加采集 `/workspace/artifacts`（排除临时中间文件）；
   - `[metadata]`：填写 `project_origin`、`required_tools`、`work_type_ratio`（与 `checks.json` 精确同步）、`domains`、`estimated_agent_steps`、`target_capabilities`、`supported_channels`、`regression_tests`；
   - `[agent]` / `[environment]` / `[verifier]`：统一 `network_mode = "no-network"`、`[verifier].environment_mode = "separate"`、资源配额与 `[agent].timeout_sec`（与 `instruction.md` 同步），以及统一环境变量（如 `$PROJECT_PATH`、`$SOURCE_ASSETS_PATH`、`$ARTIFACTS_PATH`）。
4. **环境改动后的验证与独立打包**：
   - 校验所有任务 Dockerfile 与 `.dockerignore` 一致性；
   - 运行基建防作弊、断网与通道隔离回归测试；
   - 独立交付导出默认剥离大型离线视觉权重并支持按需打包。
