# 仓颉项目当前状态与问题记录（2026-12-17）

本文档记录截至本次工作区整理时，已完成的功能、最近一次自动化验证结果、真机状态，以及尚未解决的已知问题和未测路径。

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
- Android 侧 `ProotRuntimeService.kt` 当前版本号 `0.3.6-arm64-tawc1`，使用 `tawcroot` / PRoot 同时托管 PlotPilot (`:8005`) 与 DSH (`:3080`)。

---

## 2. 最近一次本地自动化测试结果

- **Flutter 静态检查**（`flutter analyze --no-pub`）：`No issues found!`
- **Flutter 测试**（`flutter test --no-pub`）：`22` 项全部通过（`live_gateway_test.dart` 与 `widget_test.dart`）。
- **`dsh-cangjie` Vitest**（`vitest run packages/cangjie`）：`3` 个测试文件 `11` 项全部通过（`preset-composition.spec.ts` 3、`lcm.spec.ts` 3、`plotpilot-bridge.spec.ts` 5）。
- **`plotpilot-kernel` Pytest**：
  - 针对改动模块的 4 份核心单测文件（`test_autopilot_contracts_and_policy.py`、`test_phase5_delegates.py`、`test_autopilot_recovery_policy.py`、`test_context_brief.py`）：**`35 passed`**。
  - 全量 `tests/unit`（从 `plotpilot-kernel/` 目录运行）：**`1537 passed, 13 failed, 7 skipped`**。其中引发失败的 `test_ai_invocation_gateway.py` 等文件未作改动，且经与原版 `PlotPilot-4.8.1.zip` 对比确认 `test_ai_invocation_gateway.py` 与 `test_adoption_commit_prompt_version.py` 中 6 项在原版压缩包内即同样失败；其余 7 项所在上游文件同样未做修改。

---

## 3. 真机验证现况（设备 `d90f55ad`）

- 安装应用版本：`com.cangjie.novel.cangjie_app`（PRoot `RUNTIME_VERSION = 0.3.6-arm64-tawc1`）。
- 隔离测试书 `p_1797098291500_1`（`[待定]（暂代《天债契录》）`）已完整走通：**构思与立项 → Plan 卡片批准入库 → Autopilot 连续写出第 1 章《清库》（2349 字，`completed`）与第 2 章《查账》（2691 字，`completed`）**，当前 `stage=writing`、`target_chapters=100`、`auto_approve_mode=true`，第 3 章《送达》为 `draft`。

---

## 4. 已知问题与待办清单（未修复 / 未实测）

1. **提问卡等待期仍显示输入光标与「思考 正在推演」**
   - 位置：`app/lib/widgets/chat_area.dart`（`_AiMessageWidget`）。
   - 现象：当 `ask_user_question` 弹出并等待用户作答期间，当前流未结束导致 `message.isTyping` 仍为 `true`，正文尾部会同时保留 `|` 光标与 `✦ 思考 正在推演 ...`（已在手机 `p_1797098291500_1` 画面上复现）。
   - 后续修法：在 `controller.askCardVisible` 且处于末条激活回复时，暂停渲染流式光标和「正在推演」占位提示。

2. **点开右侧栏未立即强制同步 PlotPilot 状态**
   - 位置：`app/lib/services/cangjie_controller.dart`（`openRightDrawer()` 与 `_pollRuntimeTick()`）。
   - 现象：`openRightDrawer()` 目前仅切状态开关，若后台刚跑完章节且无活跃 SSE 订阅，需等待约 12 秒一次的空闲轮询或手动刷新才能更新最新章节状态，短暂仍显示缓存的 `草稿`。
   - 后续修法：在 `openRightDrawer()` 及右滑打开抽屉时按需触发 `_refreshPlotPilotState()`。

3. **旧测试书 `p_1797092498892_1`（《我的武器都是规则系》）残留历史脏结构**
   - 现象：该书在最近一轮幂等结构与恢复策略修复前提交过，目前真机上处于 `stage=planning` / `current_stage=macro_planning`、`target_chapters=3`、`chapters` 含 3 个空草稿（`摘巾`/`三问`/`买家`），`structure` 中存在两条重复的 `第1卷 · 后厨里的规则` `volume` 节点且缺失 `act`/`chapter` 节点。若需续写该书，需在手机侧重建或修补其结构节点。

4. **尚未在真机端到端实测的链路**
   - **成稿 3 级返工链路**：`pp_patch_chapter_prose`、`pp_revise_chapter_with_hint`、`pp_replay_evolution_from` 已实现并过静态检查/桥接测试，但真机暂未实走一轮“已定稿章节 → 局部修改 / 提示词重写 / 锚点重演”全流程。
   - **多模型服务商真机回归**：真机当前仅使用 DeepSeek（`deepseek-flash`）完成全流程实测，OpenAI / Anthropic 等尚未在真机配置真实密钥并联合回归。
