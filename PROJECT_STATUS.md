# 仓颉项目当前状态与问题记录（2026-12-23）

本文档记录截至本次全仓代码审查与修复整理时，已完成的功能、最近一次自动化验证与构建结果、真机状态，以及尚未解决的已知问题、待跟进优化项和未测路径。

---

## 1. 已完成模块与核心能力

### 1.1 Flutter 客户端与交互界面（`app/`）
- **主界面与流畅动效**（`app/lib/screens/home_shell.dart`、`app/lib/widgets/chat_area.dart`、`app/lib/widgets/composer_dock.dart`）：
  - 基于 `DshClient`（`/connect` + `/api/remote.mux` WebSocket）和 `LiveCangjieGateway` 实现实时流式输出，支持思考行实时推演与跑马灯摘要、工具调用实时行、1a/1b 提问分隔段与折叠式 `ask_user_question` 作答卡。
  - 集成 GFM Markdown 渲染（表格、代码块、标题左对齐流式渲染）、顶部标题栏渐变、跟流与手势打断、置底按钮。
  - 真实模型与服务商配置（`left_drawer.dart`、`bottom_sheets.dart`）：移除了预设虚假模型与演示内容，按已配置 API Key 的服务商展示模型与单色 SVG 品牌 Logo，修复模型面板与配置页叠帧及键盘误唤醒问题。
- **Plan 模式与右侧栏 PlotPilot 引擎台**（`right_drawer.dart`、`plan_blueprint_page.dart`）：
  - 支持在最新 AI 总结下方展示非阻塞内嵌 Plan 卡片，点击卡片进入全屏 `PlanBlueprintPage` 审阅完整立项方案，批准后一次性原子写入 PlotPilot。
  - 右侧栏直接展示项目心跳、审阅状态与最新章节预览，并提供「采纳并入库 / 看产物」操作及 6 个独立管理页面：
    - `bible_cast_page.dart`（设定与人物）
    - `blueprint_dag_page.dart`（剧情蓝图 / DAG）
    - `foreshadow_kg_page.dart`（伏笔与图谱）
    - `pipeline_snapshots_page.dart`（流水线与快照）
    - `immersive_reader_page.dart`（沉浸式阅读器）
    - `plan_blueprint_page.dart`（全屏立项蓝图）

### 1.2 仓颉策划内核与 PlotPilot 桥接（`dsh-cangjie/packages/cangjie/`）
- **`cangjie-critic` & `cangjie.patch.yml`**：
  - 前台策划 `CANGJIE_FOREGROUND_SYSTEM_PROMPT`：内置 4 阶段状态机、用户铁律最高优先级（Anti-Tampering & Anti-Sycophancy）、Verbalized Sampling 多路线发散、3 节拍微场景试戏与 Draft-First 协议。
  - 独立红队 `story_critic`（`maxDepth: 1`）：8 项二元审计清单（`[PASS]`/`[FAIL]` -> `【PASS】`/`【REVISE】`/`【BLOCK】`）。
- **`cangjie-lcm`**：无损长程检索（`lcm_grep` / `lcm_describe` / `lcm_expand`）与跨会话决策账本（`ledger_query` / `ledger_bind_novel` / `ledger_record` 含 `confirm_iron_rule` / `ledger_update_stage`）。
- **`cangjie-skills`**：4 个方法论技能（`craft-prewrite-blueprint`、`craft-divergence-and-simulation`、`craft-character-and-pacing`、`craft-plotpilot-protocol`）与 8 个流派技能（`genre-naodong-guize`、`genre-honghuang`、`genre-xuanhuan`、`genre-fanren-xiuxian`、`genre-dushi-yineng`、`genre-kesulu-guaitan`、`genre-wuxianliu`、`genre-lishi-jiakong`）。
- **`cangjie-plotpilot`**：
  - 草稿沙盒：`draft_read_plan` / `draft_update_section` / `draft_publish_plan`。
  - 门禁落库：`pp_commit_blueprint_plan`（含幂等结构创建与自动开启 `auto_approve_mode`）、`pp_commit_setting_update`。
  - 引擎调度：`pp_autopilot_control`（`start` / `stop` / `inspect_invocation` / `accept_invocation` / `reject_invocation` 及 `max_auto_chapters` 批次限制）。
  - 成稿 3 级返工接口：`pp_patch_chapter_prose`、`pp_revise_chapter_with_hint`、`pp_replay_evolution_from`。

### 1.3 PlotPilot 内核与 PRoot 运行时（`plotpilot-kernel/`、`runtime-proot/`）
- 修复 `autopilot_planning.py` 与 `variable_projection.py` 对 `worldbuilding` / `locations` / `characters` 变量的绑定与解包。
- 修复 `macro_planning_delegate.py`、`autopilot_routes.py` 与 `autopilot_recovery_policy.py` 中 `target_chapters` 同步、已有卷/幕/章蓝图恢复、及已完成小说扩写目标章数后的恢复路径；在 `audit_delegate.py` 强制执行 `max_auto_chapters` 单批停机而不覆盖整书目标章数。
- 修复 `context_brief.py` 与 `context_budget_allocator.py`，将用户锁定的核心铁律（`special_requirements`）稳定注入章节生成上下文。
- Android 侧 `ProotRuntimeService.kt` 当前版本号已升至 **`0.3.21-arm64-tawc2`**（使用 `tawcroot` / PRoot 同时托管 PlotPilot `:8005` 与 DSH `:3080`，覆盖升级保留用户数据）。

### 1.4 2026-12-20 真书实写（《灰塔抄梦录》）、延迟优化与包体瘦身（`0.3.16` → `0.3.19`）
- **真书实写**：在 Release 包上用真实 `deepseek-flash` 连写 2 批（`batch_chapters=2` × 2），产出 4 章 / `7,204` 字并逐字审校。
- **修复的核心缺陷**：
  1. `query_service.py`：共享内存缺 `title`、章节计数落后（`completed_chapters < current_auto_chapters`）或 `current_chapter_number` 为空时自动回落 SQLite 校准；`get_triples()` 共享内存为空时补齐 SQLite，并对缓存三元组补全 `subject`/`object` 字段（`灰塔抄梦录` 状态从 `"" / 0 / 0` 恢复为 `4 章 / 7,204 字 / 33.3%`，三元组从 `0` 恢复为 `46` 条）。
  2. `chapter_narrative_sync.py` + `cast_service.py`：停止将抽取三元组硬编码为 `entity_type="character"`，并在 `cast` 构图时过滤带括号/引号/长描述/物件后缀的非人名噪声。
  3. `action_extractor.py`：`_infer_location()` 仅接受真实地点后缀并排除动作+`在`与身体部位/器物词，杜绝 `册角不动`/`顾砚掌心里`/`纸面`/`灯下换了个位置`。
  4. `anti_ai_audit.py`：新增 `_detect_choppy_paragraphs()`，提示叙述段 `<=35` 字占比 `>=68%` 的“断句体”刷屏（实测精准命中 Ch1 `71%`、Ch2 `72%`、Ch3 `100%`、Ch4 `92%`）。
  5. **思考延迟与 UI 优化（对标 `ccch1mneyyy/dsh-go`）**：`live_cangjie_gateway.dart` 已连接时跳过 MethodChannel `getStatus()`、合并并发 `selectModel`、移除阻塞发包的 `snapshotReady.timeout(500ms)`、增加 `[CJ_LAT]` 毫秒埋点；`cangjie_controller.dart` 首个非空思考块立即 flush 并移除死代码 `LocalMockGateway`；`chat_area.dart` 修复双 `思考` 行与正文流式期间末尾 `正在推演 •••`、`开始推演…` 左对齐、尾部截断 420 字符提速。
  6. **历史冗余清理与 `.cjbin` 瘦身**：`git rm` 跟踪冗余（`aitext.lock`, `.mignore`, `design-qa*`, `audit/` 21 文件, 4 个损坏旧脚本），删本地 `tools/`（14.69 MB）、`logs/plotpilot.log`、`__pycache__` 及 `500` 个 `.tsbuildinfo`（`42.41 MB`）；`pack_backends.py` 新增 `PLOTPILOT_SKIP_ROOT_DIRS`（仅排除根目录，保留 `application/audit/` 与 `scripts/start_daemon.py`），`cangjie-backends.cjbin` 从 `78.99 MB` 降至 **`51.11 MB`**，Release APK 降至 **`186.14 MB`**。

### 1.5 2026-12-22 干净基线回退（`0.3.21-clean`）与官方 `PlotPilot-4.8.1` 核对记录
- **回退结果**：`main` 分支已将 `plotpilot-kernel/` 干净还原至 `71bf3a6d`（`0.3.20`），移除 `0.3.21`–`0.3.26` 的缓存魔改、`cangjie_engine/` 旁路与工作区实验文件；同时完整保留了 `8cb9a3e7`（`0.3.21`）中 `plotpilot-kernel/` 之外的全部 8 个文件（`immersive_reader_page.dart`、`cangjie_controller.dart`、`live_cangjie_gateway.dart`、`plotpilot_client.dart`、`chat_area.dart`、`widget_test.dart`、`runtime-proot/scripts/build_release.ps1`、`ProotRuntimeService.kt`）。原 `0.3.26`（`4a94d893`）仅保留在本地备份分支 `backup/pre-clean-0.3.26`（不推送远端）。
- **与官方 `PlotPilot-4.8.1.zip` 逐字节核对**：
  - 总量（`zip=1,944`，`git=1,907`）：`1,843` 个文件逐字节完全一致、`61` 个有内容差异（`37` 个在 `da7e29b8` 建仓前已改，`24` 个在 `0.3.11`–`0.3.20` 新增）、`3` 个新增文件、`40` 个已清理的非运行期文档/截图/Windows 脚本。
  - **全部核心引擎模块与官方 `4.8.1` 逐字节 `IDENTICAL`**：`engine/pipeline/base.py`、`context_builder.py`、`context_budget_models.py`、`recent_chapter_context.py`、`memory_engine.py`、`volume_summary_service.py`、`chapter_preplanning_service.py`、`application/governance/service.py`、`memory_orchestrator_impl.py`、`chapter-prose-generation/{system,user}.md`；`context_budget_allocator.py` 保留官方 `8000 / 5000` 配额不变，仅修了 token 加权公式、拼入 `special_requirements` 与传入 `novel_repository`。
  - 其余差异归为两类：`45` 个文件 + `tests/unit/test_cangjie_review_fixes.py` 属仓颉手机端 / PRoot 适配与实机 bugfix；剩余 `16` 个文件 + `2` 个新增文件属建仓前（`da7e29b8`）就已带入的轻量 KV 缓存补丁（详见下条）。
- **建仓前（`da7e29b8`）轻量 KV 缓存补丁记录（现状保留，待后续决定是否清理/重构）**：
  - **涉及文件**：新增 `infrastructure/ai/prompt_cache.py`、`tests/unit/infrastructure/ai/test_prompt_kv_cache.py`；修改 `domain/ai/value_objects/{prompt,token_usage}.py`、`domain/ai/services/llm_service.py`、`infrastructure/ai/provider_factory.py`、`infrastructure/ai/providers/{anthropic,openai}_provider.py`、`interfaces/api/v1/workbench/llm_control.py`、`engine/pipeline/prose_composer.py`、`application/world/services/chapter_narrative_sync.py`、`application/analyst/services/{tension_scoring_service,llm_voice_analysis_service}.py`、`application/audit/services/chapter_ai_review_service.py`、`infrastructure/ai/prompt_packages/nodes/{chapter-narrative-sync,tension-scoring}/{system,user}.md`。
  - **默认开关策略**：`prompt_cache_enabled=True`、`intra_chapter_prefix_cache=True`、`cross_chapter_static_prefix_cache=False`（跨章默认关闭）。
  - **实际影响**：
    1. **正文生成零影响**（默认配置下 `reorder_chapter_prose_prompt_if_enabled()` 原样返回，正文 Prompt 与官方 `4.8.1` 一致）。
    2. **章后 4 个分析节点仅重排位置不删信息**：将 `{foreshadow_context}` 与 `{prev_tension}` 从 `system` 移到 `user` 末尾，并统一将 `【待分析章节正文】` 置前；顺带修复了官方 `4.8.1` 中 `chapter-narrative-sync/user.md` 重复传入两次 `{content}` 的笔误。
    3. **传输层与收益局限**：增加 Anthropic `cache_control: ephemeral`、OpenAI 可选 `prompt_cache_key` 及 `/api/v1/llm-control/kv-cache` 统计；但因 4 个分析节点仍各自使用不同 `system` 提示词，在从 token 0 匹配的厂商（DeepSeek / OpenAI）下跨步骤几乎无法互相复用正文缓存。
  - **风险警示**：**切勿在当前 `0.3.20` 内核手动开启 `cross_chapter_static_prefix_cache=True`**——该版 `reorder_chapter_prose_prompt_if_enabled()` 仅保留 `character_context`、`continuity_context`、`chapter_outline`、`target_words`，开启后会丢失 `story_context`（治理预算、到期伏笔、世界观等）。

---

## 2. 最近一次本地自动化测试与构建结果

- **Flutter 静态检查**（`flutter analyze --no-pub`，`0.3.21-clean`）：`No issues found!`
- **Flutter 测试**（`flutter test --no-pub`，`0.3.21-clean`）：**`30 / 30` 全部通过**。
- **`dsh-cangjie` 构建与 Vitest**：`vitest run packages/cangjie`（`0.3.16` 验证）`3` 文件 `14` 项通过；本轮未改 `dsh-cangjie` 源码，清理 `500` 个 `.tsbuildinfo`（`42.41 MB`）。
- **`plotpilot-kernel` Pytest**（`F:\toolchain\plotpilot-venv\Scripts\python.exe`，`0.3.21-clean`）：`test_prompt_kv_cache.py` + `test_cangjie_review_fixes.py` 共 **`35 / 35` 通过**。
- **运行时打包与 APK**：以下包体数据来自 `0.3.19` 构建；`0.3.21-clean` 尚未重新打包 APK（待确认后按需执行）：
  - `cangjie-backends.cjbin` **`51.11 MB`**（`plotpilot_files=1133, dsh_files=20758, helper_files=1`，已断言含 `application/audit` 与 `start_daemon.py` 且零桌面冗余）。
  - Android Release APK：**`186.14 MB`**（调试密钥回退签名；`400.68 MB` Debug → `214.02 MB` `0.3.16` Release → `186.14 MB` `0.3.19` 精简 Release），已覆盖安装至 `d90f55ad`。

---

## 3. 真机验证现况（设备 `d90f55ad` / Xiaomi `22127RK46C` Android 15，已连接）

- **已安装版本**：`com.cangjie.novel.cangjie_app` Release APK（`RUNTIME_VERSION = 0.3.19-arm64-tawc1`，冷启动 `466 ms`，升级解压启动 `16s`，`PP=200` / `DSH=401`）。
- **真书实写《灰塔抄梦录》**：完成 4 章 / `7,204` 字实写与逐字审校，验证 `status`（`4 章 / 7,204 字 / 33.3%`）、`triples`（`46` 条完整实体名）、`cast` 过滤及 `断句体` 检测全部生效；实测临时书已删除（保留用户 5 本书）。
- **`[CJ_LAT]` 思考延迟实测**：客户端发前 `connected=0ms / session=0ms / model=0ms / prompt_sent=16–30ms`；首条冷新对话 `3,067ms -> 1,956ms`；同会话追问 `732ms -> 378ms/471ms`（正文 `672ms`）；预热后新对话 `2,304ms -> 491ms/791ms`（正文 `1,076ms`）。

---

## 4. 已知问题与待办清单

1. **~~提问卡等待期仍显示输入光标与「思考 正在推演」~~（代码已修复，待真机复核）**
   - 位置：`app/lib/widgets/chat_area.dart`（`_AiMessageWidget`）。
   - 修复：`isWaitingForAsk` 时隐藏 `_TypingPlaceholder` 与 `_BlinkingCaret`，并将 `showCaret` 与 `truncateAtBudget` 解耦；已通过 Widget 回归测试覆盖。

2. **~~点开右侧栏未立即强制同步 PlotPilot 状态~~（代码已修复，待真机复核）**
   - 位置：`app/lib/services/cangjie_controller.dart`（`openRightDrawer()` 与 `_pollRuntimeTick()`）。
   - 修复：`openRightDrawer()` 打开时立即触发 `_refreshPlotPilotState()` 并在运行态挂载 SSE；已通过 Widget 回归测试覆盖。

3. **真书实写暴露的写作与内核增强点（已记录，供下一轮排期）**
   - **成稿“断句体”与字数达标率**：实写 Ch1–Ch4 叙述短段占比 `71%–100%`，Ch3 仅 `1,139` 字（目标 `2,200` 字），需在写作 Prompt/审校环节加“合并叙述段”与低字数扩写门禁。
   - **尊重作者预设章纲与时间线锁**：`act_planning` 会覆盖预置章节标题/微节拍并产生时间锚点漂移（`三年前` → `七年前`），应优先消费用户已写好的 `hint`/`micro_beats` 与 `timeline_notes`。
   - **伏笔核销过早与对白人称穿帮**：章后分析需区分“再次提及”与“核心疑问已揭晓”；加强人物在场清单与对白视角校验（防止第 4 章出现面对主角说“他”）。
   - **三元组旧关系 ID 映射 & 多服务商密钥**：`p_1797098291500_1` 早期 `manual` 三元组仍存 `char_1`–`char_4`；多服务商真机切换待用户配置 OpenAI/Anthropic Key 后验证。
   - **可选二档冗余与正式签名**：`plotpilot-kernel/frontend/`（12.31 MB Vue 桌面端，已排除出 `.cjbin`）、`scripts/evaluation/`、`vendor/lossless-claw/` 视后续是否保留桌面端/离线评测再决定；正式分发前需配置 `app/android/key.properties`。

---

## 5. 延后 / 后续可选工程优化项

- **PlotPilot 内核边界**：`replay_from` 仅标 `stale` 而非自动重建演进与图谱、`rollback_to_snapshot` 孤儿表清理、`QueryService` 0-based `current_act` 章号换算、`daemon_process.pid` 透出。
- **跨端一致性与性能**：服务端原生原子 `blueprint-commit` 事务接口（当前客户端已对新建书加失败 `deleteNovel` 回滚）；三元组 `char_N` ID 转中文名显示；会话从整块 JSON 迁至 SQLite/分文件；`HomeShell` 大范围 `AnimatedBuilder` 拆分；不同服务商下同名裸模型 ID 冲突；配置真实 `app/android/key.properties` 后打瘦身 Release APK。
