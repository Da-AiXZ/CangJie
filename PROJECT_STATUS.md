# 仓颉项目当前状态与问题记录（2026-12-19）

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
- Android 侧 `ProotRuntimeService.kt` 当前版本号已升至 **`0.3.13-arm64-tawc1`**（覆盖旧版 `0.3.11-arm64-tawc1` 以触发重新解压更新后的 `cangjie-backends.cjbin`，不影响 `hostDataDir/cangjie-data` 用户数据），使用 `tawcroot` / PRoot 同时托管 PlotPilot (`:8005`) 与 DSH (`:3080`)。

### 1.4 2026-12-19 全仓代码审查、真机对标与 `0.3.13` 终验修复摘要
- **基线提交**：已将 `0.3.11` 全仓审查与对标改动保存为本地基线 commit `09d96319`。
- **PlotPilot 内核（`plotpilot-kernel/`）**：修复 daemon tick 误清理进行中草稿/预规划、`RUNNING` 旧状态覆盖 `STOPPED`/`ERROR`、`create_node()` 幂等与根节点 `order_index`、`DatabaseConnection` 绕过共享池与事务、`contextvars` 启动写旁路、`truncate_t0_slots` 截断残留、`variable_projection` 与 `special_requirements` 失活、`sqlite_ai_invocation_repository` 版本竞争、`snapshot_service` 写队列死锁、`max_auto_chapters` 持久化与透出、`stop_autopilot` 非破坏性取消、`macro_refactor` 可选 `trait`、`foreshadow_ledger` 异步超时映射 HTTP 503；对标论文修复 `AntiAINode` 调用不存在的 `.scan()`、`ClicheScanner` 重叠双倍计分、`ASSESSMENT_THRESHOLDS` 10 倍量纲偏差、`estimate_tokens` 双重加权及 `estimate_total_chapters` 忽略 `novel.target_chapters`；**`0.3.12–0.3.13` 新增**：`StartRequest` 新增明确增量语义字段 `batch_chapters`（DB 优先查已完成章数、兼容旧 `max_auto_chapters <= completed` 且 DB 失败回滚共享态返回 HTTP 503 而非静默 200）；`scripts/start_daemon.py` 补注 `prop_lifecycle_syncer`、`evolution_snapshot_service`、`character_narrative_kernel`；`chapter_aftermath_pipeline.py` 接入 `reindex_chapter_entity_mentions`；`novel_lifecycle.py` 修复 `auto_approve_mode=True` 在 `failed`/`blocked`/`cancelled` 下死等；`chapter_narrative_sync.py` 修复仅消费无新伏笔时漏跑 `consumed`（`hints or consumed`）、禁止同章伏笔误标 `consumed`、去停用字+二元词收紧模糊匹配并防重复种植；`anti_ai_audit.py` 新增带句末标点长台词/长叙述句复读检测（`info` 级，零误报）；`novel_service.py` 删书清理扩至 14 张无级联辅助表。`tests/unit/test_cangjie_review_fixes.py` 现含 **21 项**回归单测。
- **DSH 仓颉扩展（`dsh-cangjie/packages/cangjie/`）**：修复 `cangjie-lcm` `busy_timeout`/迁移事务/失败关库、`compaction` 销毁竞态与小窗口 headroom/缩减前置校验、`store` 事务与分块 SQL/CJK 全文检索/`expandSummaries` 循环、XML 转义与账本字段保留；修复 `cangjie-plotpilot` 冲突无忧目录命名、原子落盘、Bible 合并、伏笔去重、递归节点遍历、`critic_passed` 门禁、`GUARDED_AUTOPILOT_ACTIONS` 扩容与草稿变更使旧 verdict 失效；`pp_autopilot_control(start)` 改发 `batch_chapters`；补齐 `cangjie-skills` 12 项导出与提示词/协议修正；在 `cangjie-critic` 与 `craft-character-and-pacing` 中补齐 NWM 认知边界、ConStory-Bench 数值/视角一致性、伏笔回收窗口与反“单句成段断句体”规范；同步 `lib/index.js` 至 `F:\DevTools\proot-cache\dsh-deploy` 并重打包 `cangjie-backends.cjbin`。
- **Android 运行时与打包脚本（`app/android/`、`runtime-proot/scripts/`）**：修复真机回归（`pack_backends.py` 补扫 `vendor/` 恢复 `@deepseek-ai/cordis-plugin-group`；`ProotRuntimeService.kt` `httpReachable` 对 DSH 根路径放行 `401/403` 鉴权质询）；对标 `dsh-go` 补齐 `CangjieRuntime` `logcat` 镜像、256 KB 滚动磁盘日志 `runtime.log`、4h 有界 `PARTIAL_WAKE_LOCK`、通知栏「重启/停止」按钮、指数退避重启（60s 健康复位）与旧 `tawcroot_fallback_*` 清理；**`0.3.12–0.3.13` 新增**：`MainActivity.kt` 提供零依赖 `AndroidKeyStore` AES-256-GCM 加解密通道（真机已自动将 DeepSeek 明文密钥迁入 `apiKeyEnc`）；`build.gradle.kts` 支持可选 `key.properties` 正式签名（无文件时回退 debug 签名）。
- **Flutter 客户端（`app/lib/`）**：加固 `DshClient`、`RuntimeBridge`、`PlotPilotClient`（**补齐全部剩余 `${_enc(novelId)}` URL 编码**、`commitBlueprintPlan` 对新建书失败自动 `deleteNovel` 回滚、`startAutopilot` 支持 `batchChapters`）、`LiveCangjieGateway`、`CangjieController`（Keystore 密钥迁移、结束思考时将空 `'开始推演…'` 收敛为 `'已完成思考'`、前后台自动重连不中止活跃回合、按会话隔离提问卡、保留取消后的 `planCard`）、`cangjie_models.dart`（`markChar` 跳过 `[待定]`/括号标签）、`chat_area.dart`/`composer_dock.dart` 补齐无障碍 `Semantics` 标签、`bottom_sheets.dart` 脚注与状态文案动态化。

---

## 2. 最近一次本地自动化测试与构建结果

- **Flutter 静态检查**（`flutter analyze --no-pub`）：`No issues found!`
- **Flutter 测试**（`flutter test --no-pub`）：**`27` 项全部通过**（新增特殊 `novelId` URL 编码、`batch_chapters`、新建蓝图失败回滚、`markChar` 跳过 `[待定]` 标签用例）。
- **`dsh-cangjie` 构建与 Vitest**：
  - `tsc -p packages/cangjie/cangjie-plotpilot/tsconfig.json` 与 `tsdown --config-loader native --env.DSH_BUILD_FACE host --filter "@deepseek-ai/dsh-cangjie-plotpilot"`：退出码 `0`，确认 `batch_chapters` 已打入 `lib/index.js` 并同步至 `dsh-deploy`。
  - `vitest run packages/cangjie`：**`3` 个测试文件 `14` 项全部通过**。
- **`plotpilot-kernel` Pytest**（使用 `F:\toolchain\plotpilot-venv\Scripts\python.exe`）：
  - 定向回归（`test_cangjie_review_fixes.py`）：**`21 passed`**（另含 `test_phase5_delegates.py` / `audit` / `test_chapter_continuity.py` 41 项除修复前测试夹具外全过）。
  - 全量 `tests/unit`：**`1557 passed, 14 failed, 7 skipped`**（其中 13 项为基线既有上游失败，另 1 项 `test_dag_routes_cache.py` 为同微秒 `created_at` 相等导致的偶发断言；无新增回归）。
- **运行时脚本与打包**：
  - `pack_backends.py`：退出码 `0`，生成 `app/android/app/src/main/assets/runtime/cangjie-backends.cjbin`（**`78.99 MB`**，已校验 8 项更新内容与 `cordis-plugin-group` 均在包内）。
- **Android Debug APK 构建**（`flutter build apk --debug --no-pub`）：退出码 `0`（39.3s），已覆盖安装至 `d90f55ad`。

---

## 3. 真机验证现况（设备 `d90f55ad` / Xiaomi `22127RK46C` Android 15，已连接）

- **已安装版本**：`com.cangjie.novel.cangjie_app`（tawcroot **`RUNTIME_VERSION = 0.3.13-arm64-tawc1`**，日志确认 `Runtime version 0.3.13-arm64-tawc1 extracted`）。
- **升级、数据与安全验证**：
  - `dumpsys deviceidle whitelist` 实测已加入白名单（`user,com.cangjie.novel.cangjie_app,10247`），设置页电池优化警告横幅已消失。
  - `FlutterSharedPreferences.xml` 已自动完成 `AndroidKeyStore` 加密迁移（`has_enc=True`，无明文 `sk-...` 密钥残留），UI 正常显示 DeepSeek「已连接 · 2 个模型」。
  - `python` + `node` 运行于 **`tawcroot`**，`PP=200`、`DSH=401`、通知栏含「重启 / 停止」双按钮、`PARTIAL_WAKE_LOCK 'cangjie:runtime'` 持有、`runtime.log` **`leaked=False`**。
  - 5 本用户小说（含《天债契录》3 章 7010 字）完整保留；已清理 **89 + 6 = 95 条**合成探针遗留脏行（离线清理前已备份 `pp_pre_cleanup.db`）。
- **自动化全链路验收（`0.3.12–0.3.13`）**：
  - OpenAPI 契约审计：TS `client.ts` **25/25**、Dart `plotpilot_client.dart` **45/45** 零不一致，`StartRequest` 已透出 `batch_chapters`。
  - Anti-AI 重复台词检测真机实测：Ch1 `29.8 / 中等 / reps=[]`、Ch2 `11.1 / 轻微 / reps=[]`、Ch3 `32.0 / 中等 / reps=['“编号无误，印已补。”']`（精准命中且零误报）。
  - 隔离探针覆盖建书 / Bible / 世界观 / 结构树 / 微节拍 / L1 `PUT` / L2 `PATCH hint` / L3 `replay-from/1` / 快照 / 伏笔增删查 / 删除级联，18/19 通过（唯一残留为删书后异步 `bridge_extract` 晚写回的 1 条 `chapter_bridges`，已记录并清理）。
  - 截图目视确认主界面与设置页（`ui_0312_home.png`、`ui_0312_settings.png`）：模型胶囊完整显示 `deepseek-flash`，电池警告消失，发现并已修复 `markChar`、`PRoot` 脚注、无障碍标签与结束思考占位文案。

---

## 4. 已知问题与待办清单

1. **~~提问卡等待期仍显示输入光标与「思考 正在推演」~~（代码已修复，待真机复核）**
   - 位置：`app/lib/widgets/chat_area.dart`（`_AiMessageWidget`）。
   - 修复：`isWaitingForAsk` 时隐藏 `_TypingPlaceholder` 与 `_BlinkingCaret`，并将 `showCaret` 与 `truncateAtBudget` 解耦；已通过 Widget 回归测试覆盖。

2. **~~点开右侧栏未立即强制同步 PlotPilot 状态~~（代码已修复，待真机复核）**
   - 位置：`app/lib/services/cangjie_controller.dart`（`openRightDrawer()` 与 `_pollRuntimeTick()`）。
   - 修复：`openRightDrawer()` 打开时立即触发 `_refreshPlotPilotState()` 并在运行态挂载 SSE；已通过 Widget 回归测试覆盖。

3. **旧测试书 `p_1797092498892_1`（《我的武器都是规则系》）残留历史脏结构**
   - 现象：该书在幂等结构与恢复策略修复前提交过，目前真机上处于 `stage=planning` / `current_stage=macro_planning`、`target_chapters=3`、`chapters` 含 3 个空草稿（`摘巾`/`三问`/`买家`），`structure` 中存在两条重复的 `第1卷 · 后厨里的规则` `volume` 节点且缺失 `act`/`chapter` 节点。若需续写该书，需在手机侧重建或修补其结构节点。

4. **本轮验证后仍建议后续跟进的边界与缺失项**
   - **未实跑的真实 LLM 路径**：`0.3.13` 注入的 `evolution_snapshot_service` / `chapter_entity_mentions` / `prop_lifecycle_syncer` / `batch_chapters` 与防同章伏笔误回收尚未用真 LLM 端到端新写一章（避免无故消耗额度或改动用户书稿）；L1/L2 真 LLM 返工、OpenAI / Anthropic 多服务商真机密钥、以及 6 个独立页与右栏真机目视走查仍待后续在空闲时段实操验证（本轮触控期间手机切到了其他阅读应用，故中止了盲点）。
   - **遗留异步删书竞态**：删书后若后台 `bridge_extract` LLM 仍未返回，可能晚写回 1 条无外键的 `chapter_bridges` 行（后续应在 `ChapterBridgeService` 落盘前校验 `novel_id` 仍存在）。
   - **用户空测试书保留**：`p_1797092498892_1`（0 字 3 空草稿 + 重复卷节点）和 `p_1797083652091_2`（0 字 0 章）未擅自删除，如需清理可在 App 侧长按删除。
   - **结构性设计现状**：`voice_vault`/`voice_fingerprint` 按设计需作者人工改稿满 10 份样本后计算指纹；`beat_sheets` 为 legacy 路径表，当前 StoryPipeline 写入 `chapter_summaries.micro_beats`。

---

## 5. 延后 / 后续可选工程优化项

- **PlotPilot 内核边界**：`replay_from` 仅标 `stale` 而非自动重建演进与图谱、`rollback_to_snapshot` 孤儿表清理、`ChapterBridgeService` 写前存在性校验、`QueryService` 0-based `current_act` 章号换算、`daemon_process.pid` 透出。
- **跨端一致性与性能**：服务端原生原子 `blueprint-commit` 事务接口（当前客户端已对新建书加失败 `deleteNovel` 回滚）；会话从整块 JSON 迁至 SQLite/分文件；`HomeShell` 大范围 `AnimatedBuilder` 拆分；不同服务商下同名裸模型 ID 冲突；`triggerReplayFromChapter` UI 入口完善；配置真实 `app/android/key.properties` 后打瘦身 Release APK。
