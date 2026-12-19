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
- Android 侧 `ProotRuntimeService.kt` 当前版本号已升至 **`0.3.16-arm64-tawc1`**（覆盖旧版 `0.3.13-arm64-tawc1` 以触发重新解压更新后的 `cangjie-backends.cjbin`，不影响 `hostDataDir/cangjie-data` 用户数据），使用 `tawcroot` / PRoot 同时托管 PlotPilot (`:8005`) 与 DSH (`:3080`)。

### 1.4 2026-12-19 全仓代码审查、真机对标与 `0.3.16` 终验修复摘要
- **历史存档**：本地基线 `09d96319` -> `0.3.13` 存档 `485adb22` -> 本轮 `0.3.14–0.3.16` 全链路真 LLM 与 UI 走查修复。
- **`0.3.14–0.3.16` 新抓并根治的 8 项真实缺陷**：
  1. **`sqlite_bible_repository.py` + `plotpilot_client.dart` 跨书主键冲突（致命）**：两本书同时使用 `char_1`/`loc_1`/`ws_1`/`tl_1`/`st_1` 时 `PUT /bible` 报 `UNIQUE constraint failed: bible_style_notes.id`（且 `INSERT OR REPLACE` 会跨书覆写人物/地点）；现已加 `_resolve_scoped_id` 跨书隔离与客户端 `novelId` 前缀作用域。
  2. **`chapter_bridge_service.py` 异步删书晚写孤儿**：`_save_bridge` 落盘前校验 `novels` 表仍存在 `novel_id`，经真机删书压测（L1 `PUT` 后 0.3s 删书）确认 14 张辅助表 **0 孤儿**。
  3. **`sqlite_anti_ai_audit_repository.py` 漏写 `commit()`**：`upsert` 更新与插入后均补 `self.db.commit()`，并新增独立连接可见性单测。
  4. **`home_shell.dart` `PopScope` 位于 `AnimatedBuilder` 外导致抽屉/弹窗打开时返回键直接退 App**：移入 `AnimatedBuilder` 后真机实测右侧栏按返回键仅收起抽屉、停留在 App 内。
  5. **`live_cangjie_gateway.dart` 知识图谱三元组空头空尾 `(, 从属听命于, )`**：补齐 `subject_id`/`object_id`/`subject_name`/`object_name` 回退，35 条三元组全部恢复显示真实实体。
  6. **`live_cangjie_gateway.dart` 设定与人物页混入非人物与 `char_2`**：改为优先取 Story Bible 干净人物名单并过滤原始 ID，右侧栏现干净显示 `4 人`。
  7. **`cangjie_controller.dart` `_syncNovelsFromPlotPilot()` 清理探针残留**：忽略并自动清理 `__cangjie_*` 与远端已删空对话 `p_*` 书目；同时已长按删除两本残留《我的武器都是规则系》旧测试书，左侧栏现为干净 **`小说 3`**。
  8. **UI 细节**：`chat_area.dart` 将历史空思考占位 `'开始推演…'` 统一显示为 `'已完成思考'`；`immersive_reader_page.dart` 空 `goal` 时回退显示 `constraint`（隐藏空 `'目标：'`）；`pipeline_snapshots_page.dart` 修复 `'PlotPilot 缓存'` 截断并格式化快照本地时间。

---

## 2. 最近一次本地自动化测试与构建结果

- **Flutter 静态检查**（`flutter analyze --no-pub`）：`No issues found!`
- **Flutter 测试**（`flutter test --no-pub`）：**`27` 项全部通过**（新增特殊 `novelId` URL 编码、`batch_chapters`、新建蓝图失败回滚、`markChar` 跳过 `[待定]` 标签用例）。
- **`dsh-cangjie` 构建与 Vitest**：
  - `tsc -p packages/cangjie/cangjie-plotpilot/tsconfig.json` 与 `tsdown --config-loader native --env.DSH_BUILD_FACE host --filter "@deepseek-ai/dsh-cangjie-plotpilot"`：退出码 `0`，确认 `batch_chapters` 已打入 `lib/index.js` 并同步至 `dsh-deploy`。
  - `vitest run packages/cangjie`：**`3` 个测试文件 `14` 项全部通过**。
- **`plotpilot-kernel` Pytest**（使用 `F:\toolchain\plotpilot-venv\Scripts\python.exe`）：
  - 定向回归（`test_cangjie_review_fixes.py`）：**`24 passed`**（新增晚写桥段守卫、跨书 Bible 主键冲突隔离、`anti_ai_audits` `commit()` 可见性单测）。
  - 全量 `tests/unit`：**`1557 passed, 14 failed, 7 skipped`**（其中 13 项为基线既有上游失败，另 1 项 `test_dag_routes_cache.py` 为同微秒 `created_at` 相等导致的偶发断言；无新增回归）。
- **运行时脚本与打包**：
  - `pack_backends.py`：退出码 `0`，生成 `app/android/app/src/main/assets/runtime/cangjie-backends.cjbin`（**`78.99 MB`**，已校验 8 项更新内容与 `cordis-plugin-group` 均在包内）。
- **Android Debug APK 构建**（`flutter build apk --debug --no-pub`）：退出码 `0`（39.3s），已覆盖安装至 `d90f55ad`。

---

## 3. 真机验证现况（设备 `d90f55ad` / Xiaomi `22127RK46C` Android 15，已连接）

- **已安装版本**：`com.cangjie.novel.cangjie_app`（tawcroot **`RUNTIME_VERSION = 0.3.16-arm64-tawc1`**，`PP=200` / `DSH=401`）。
- **真 LLM 双章端到端验收（`0.3.15` 实跑隔离新书 `__cangjie_llm_e2e__`）**：
  - 故意传入跨书冲突主键（`char_1`/`char_2`/`loc_1`/`ws_1`/`st_1`）-> `PUT /bible` 返回 **HTTP 200**，零 `UNIQUE constraint failed`。
  - 第 1 次 `POST /start {"batch_chapters": 1}` -> `max_auto_chapters=1`，写完第 1 章（1883 字，Anti-AI `26.6 / 中等`，`reps=[]`，`same_ch_consumed=0`）后自动停机（`target_chapters=20` 不变），自动产出 `chapter_evolution_snapshots=1`、`chapter_entity_mentions=1`、`chapter_bridges=1`、`chapter_guardrail_snapshots=1`。
  - 第 2 次 `POST /start {"batch_chapters": 1}` -> `max_auto_chapters=2`（增量语义实证），写完第 2 章（1427 字，平均段长 `20.3` 字，平均句长 `16.8` 字，Anti-AI **`7.0 / 纯净`**，`reps=[]`）后自动停机，演进快照升至 **`2`**、实体提及升至 **`3`**；上一轮 `0.3.14` 亦实证 Ch1 埋伏笔在 Ch2 跨章成功回收（`resolved_chapter=2`）。
  - L3 `POST /evolution/replay-from/1` -> **`stale_count=2`**（Autopilot 自动写书已可走 L3 重演！）；L2 `PATCH /hint` HTTP `200`。
  - L1 `PUT` 后 0.3s 立即删书 -> 14 张辅助表 **0 孤儿**（`orphans=[]`），并已删除 2 本 0 字旧《我的武器都是规则系》测试书，保留 3 本书（天下、天债契录、洪荒）。
- **全页面 UI 交互走查与真实 DSH 对话（`0.3.16` 聚焦校验自动化）**：
  - 左侧栏显示干净 **`小说 3`**（`天` 头像修复生效，长按删书实测成功）。
  - 右侧栏按返回键仅收起抽屉、停留在 App 内（`PopScope` 修复生效）。
  - 设定与人物（干净 `4 人`）、剧情蓝图 DAG、伏笔账与知识图谱（`已回收`/`拟第 X 章收` + 真实三元组 `(陶十三, 债权登记人, 柳氏)` 等）、流水线与快照（`PlotPilot 缓存` 无截断 + 本地时间 `2026-12-13 02:18`）、沉浸式阅读器（无空 `'目标：'` + 导出 Markdown 菜单）、立项蓝图总览全部目视通过。
  - App 内实发真实 DSH 对话 `Please_reply_OK_only` -> 6 秒返回 **`OK`**，无卡死光标与 `'开始推演…'`。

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

4. **当前仅剩的非阻塞小项与可选后续增强**
   - **三元组旧关系 ID 映射**：`p_1797098291500_1` 中少数早期 `manual` 关系三元组仍存原始 `char_1`/`char_2`/`char_3`/`char_4`（已在 `ui_0316f_triples.png` 实见），后续可在 `live_cangjie_gateway.dart` 建 `id -> name` 映射表顺手翻译为角色名。
   - **多服务商真机密钥**：当前真机仅配置了 DeepSeek Key（OpenAI / Anthropic 未填 Key），如后续补充其他厂商密钥可再跑一轮真机切换验证。
   - **结构性设计现状**：`voice_vault`/`voice_fingerprint` 按设计需作者人工改稿满 10 份样本后计算指纹；`beat_sheets` 为 legacy 路径表，当前 StoryPipeline 写入 `chapter_summaries.micro_beats`。

---

## 5. 延后 / 后续可选工程优化项

- **PlotPilot 内核边界**：`replay_from` 仅标 `stale` 而非自动重建演进与图谱、`rollback_to_snapshot` 孤儿表清理、`QueryService` 0-based `current_act` 章号换算、`daemon_process.pid` 透出。
- **跨端一致性与性能**：服务端原生原子 `blueprint-commit` 事务接口（当前客户端已对新建书加失败 `deleteNovel` 回滚）；三元组 `char_N` ID 转中文名显示；会话从整块 JSON 迁至 SQLite/分文件；`HomeShell` 大范围 `AnimatedBuilder` 拆分；不同服务商下同名裸模型 ID 冲突；配置真实 `app/android/key.properties` 后打瘦身 Release APK。
