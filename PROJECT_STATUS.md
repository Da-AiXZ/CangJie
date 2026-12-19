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
- Android 侧 `ProotRuntimeService.kt` 当前版本号已升至 **`0.3.11-arm64-tawc1`**（覆盖旧版 `0.3.6-arm64-tawc1` 以触发重新解压更新后的 `cangjie-backends.cjbin`，不影响 `hostDataDir/cangjie-data` 用户数据），使用 `tawcroot` / PRoot 同时托管 PlotPilot (`:8005`) 与 DSH (`:3080`)。

### 1.4 2026-12-19 全仓代码审查与真机对标修复摘要
- **PlotPilot 内核（`plotpilot-kernel/`）**：修复 daemon tick 误清理进行中草稿/预规划、`RUNNING` 旧状态覆盖 `STOPPED`/`ERROR`、`create_node()` 幂等与根节点 `order_index`、`DatabaseConnection` 绕过共享池与事务、`contextvars` 启动写旁路、`truncate_t0_slots` 截断残留、`variable_projection` 与 `special_requirements` 失活、`sqlite_ai_invocation_repository` 版本竞争、`snapshot_service` 写队列死锁、`max_auto_chapters` 持久化与透出、`stop_autopilot` 非破坏性取消、`macro_refactor` 可选 `trait`、`foreshadow_ledger` 异步超时映射 HTTP 503；对标论文修复 `AntiAINode` 调用不存在的 `.scan()`、`ClicheScanner` 重叠双倍计分、`ASSESSMENT_THRESHOLDS` 10 倍量纲偏差、`estimate_tokens` 双重加权及 `estimate_total_chapters` 忽略 `novel.target_chapters`。新增 `tests/unit/test_cangjie_review_fixes.py`（15 项单测）。
- **DSH 仓颉扩展（`dsh-cangjie/packages/cangjie/`）**：修复 `cangjie-lcm` `busy_timeout`/迁移事务/失败关库、`compaction` 销毁竞态与小窗口 headroom/缩减前置校验、`store` 事务与分块 SQL/CJK 全文检索/`expandSummaries` 循环、XML 转义与账本字段保留；修复 `cangjie-plotpilot` 冲突无忧目录命名、原子落盘、Bible 合并、伏笔去重、递归节点遍历、`critic_passed` 门禁、`GUARDED_AUTOPILOT_ACTIONS` 扩容与草稿变更使旧 verdict 失效；补齐 `cangjie-skills` 12 项导出与提示词/协议修正；在 `cangjie-critic` 与 `craft-character-and-pacing` 中补齐 NWM 认知边界、ConStory-Bench 数值/视角一致性、伏笔回收窗口与反“单句成段断句体”规范；同步重新构建的 `lib/*` 与 `skills/*` 至 `F:\DevTools\proot-cache\dsh-deploy` 并重打包 `cangjie-backends.cjbin`。
- **Android 运行时与打包脚本（`app/android/`、`runtime-proot/scripts/`）**：修复真机回归（`pack_backends.py` 补扫 `vendor/` 恢复 `@deepseek-ai/cordis-plugin-group`；`ProotRuntimeService.kt` `httpReachable` 对 DSH 根路径放行 `401/403` 鉴权质询）；对标 `dsh-go` 补齐 `CangjieRuntime` `logcat` 镜像、256 KB 滚动磁盘日志 `runtime.log`、4h 有界 `PARTIAL_WAKE_LOCK`、通知栏「重启/停止」按钮、指数退避重启（60s 健康复位）与旧 `tawcroot_fallback_*` 清理；加固 `TarGzExtractor.kt`（含 `OsConstants.S_ISLNK`）、`TawcrootHelper.kt`、`MainActivity.kt`（新增电池优化检测与跳转）、`network_security_config.xml` 与 `android:allowBackup="false"`；修复 `build_smoke_rootfs.py`、`pack_backends.py`、`boot-cache.mjs`。
- **Flutter 客户端（`app/lib/`）**：加固 `DshClient`、`RuntimeBridge`、`PlotPilotClient`、`LiveCangjieGateway`、`CangjieController`（`_disposed` 保护、`openRightDrawer()` 立即刷新、`onAppResumed()` 前后台自动重连不中止活跃回合、按会话隔离提问卡、保留取消后的 `planCard`）、聊天区（提问等待期隐藏光标与推演占位、手势/控制器释放）、设置页运行时卡片（电池优化「未豁免 · 去豁免」提示、「日志/复制/重启/停止」按钮）及各独立页弹窗与键盘适配。

---

## 2. 最近一次本地自动化测试与构建结果

- **Flutter 静态检查**（`flutter analyze --no-pub`）：`No issues found!`
- **Flutter 测试**（`flutter test --no-pub`）：**`26` 项全部通过**（含提问等待态、右栏刷新、前后台重连、小视口防溢出、模型胶囊宽度与删除小说/对话不变式用例）。
- **`dsh-cangjie` 构建与 Vitest**：
  - `tsc -b` 与 `tsdown --config-loader native --env.DSH_BUILD_FACE host`（含 `cangjie-plotpilot` 独立重编）：退出码 `0`。
  - `vitest run packages/cangjie`：**`3` 个测试文件 `14` 项全部通过**。
- **`plotpilot-kernel` Pytest**（使用 `F:\toolchain\plotpilot-venv\Scripts\python.exe`）：
  - 核心与新增回归测试（`test_cangjie_review_fixes.py` 16 项 + `test_phase5_delegates.py` 11 项）：**`27 passed`**；上一轮 `test_cangjie_review_fixes.py` + `test_cliche_scanner.py` + `test_context_lifecycle.py` **`32 passed`**。
  - 全量 `tests/unit`：**`1553 passed, 13 failed, 7 skipped`**（与修复前基线 `1537 passed, 13 failed, 7 skipped` 的失败集合完全一致，无新增回归）。
- **运行时脚本与打包**：
  - `pack_backends.py`：退出码 `0`，生成 `app/android/app/src/main/assets/runtime/cangjie-backends.cjbin`（**`78.99 MB`**，`2026/12/19 5:17:10`）。
- **Android Debug APK 构建**（`flutter build apk --debug --no-pub`）：退出码 `0`，产出 `app/build/app/outputs/flutter-apk/app-debug.apk`（**`400.67 MB`**，`2026/12/19 5:18:03`）。

---

## 3. 真机验证现况（设备 `d90f55ad` / Xiaomi `22127RK46C` Android 15，已连接）

- **已安装版本**：`com.cangjie.novel.cangjie_app`（tawcroot **`RUNTIME_VERSION = 0.3.11-arm64-tawc1`**）。
- **升级与数据保留**：从 `0.3.6` 覆盖升级至 `0.3.11`，原有 5 本书（含 `p_1797098291500_1`《天债契录》3 章 7010 字）、`cangjie-lcm.db`、`.credentials.yaml`、`sessions`、`drafts` 完整保留。
- **双核运行与保活验证（对标 `dsh-go`）**：
  - `python` (`482`) 与 `node` (`486`) 直接运行于 **`tawcroot`**（无 PRoot 回退），`PP=200`、`DSH=401`。
  - 通知栏显示 **`双核运行中 · PlotPilot + dsh`**，含 **`重启` / `停止`** 两个 `startService` 操作按钮。
  - `files/cangjie-data/runtime.log` 跨 `am force-stop` 保留历史日志，`logcat -s CangjieRuntime` 正常镜像，已检 **`NO_RAW_TOKEN_LEAK`**。
  - `dumpsys power` 确认运行期持有 `PARTIAL_WAKE_LOCK 'cangjie:runtime'`（停止释放、启动重取）。
  - 解压前新增 `1 GB` 可用空间保护（真机 `/data/user/0` 当前剩余 `36 GB`）；`DshClient`/`LiveCangjieGateway` 增加 `_connectedDshToken` 轮换重连。
  - 底部模型胶囊在真机屏已完整显示 **`deepseek-flash`**（不再压缩成 `dee...`）。
  - `KEYCODE_HOME` 退后台 3s 后双核同 PID 存活；`dumpsys deviceidle whitelist` 实测 `NOT_WHITELISTED`（设置页已增加提醒与「去豁免」跳转）。
- **Track B 真实 LLM 写章与接口验证**：
  - OpenAPI 契约审计：TS `client.ts` **25 项** / Dart `plotpilot_client.dart` **44 项** 路径与 HTTP 方法 **0 mismatch**。
  - 在 `p_1797098291500_1`（《天债契录》）用真实 `deepseek-flash` 实跑 **第 3 章《送达》**（1970 字、`completed`、张力 **69/100**、KV 前缀缓存请求命中率 **`55.6%`**，`target_chapters=100` 保持不变、`max_auto_chapters=1` 正常停机，零 `FOREIGN KEY` / `database is locked` 报错）：
    - 段落数较 Ch2 **`184 → 94`（-49%）**，平均段长 **`14.6 → 21.0` 字/段（+44%）**，平均句长 **`8.7 → 10.8` 字（+24%）**。
    - Anti-AI 评定 **`30.5 / 中等`**（精准命中 `1` 处 `指尖泛白` + `3` 处破折号，0 重叠误报）。
    - `/foreshadow-ledger` 实测已恢复透出 `suggested_resolve_chapter` / `resolve_chapter_window` / `importance`，且 Flutter 侧修复了 `status == 'consumed'` 识别与副标题回收窗展示。
    - 删除探针书后 `evolution/snapshots` 确认零孤儿残留。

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

4. **二次全盘排查新发现的剩余边界 / 待跟进项**
   - **语义与管线深层差异**：`audit_delegate.py:581` 中 `max_auto_chapters` 目前按全书累计 `completed_count >= max_auto` 判定（若书已有 3 章，传 `max_auto_chapters=2` 会在第 4 章后即停，而非再写 2 章）；`chapter_evolution_snapshots` 目前仅在手动 `PUT /chapters/{n}` 时写入，Autopilot 写作链路未自动写入；`voice_fingerprint` / `voice_vault` / `chapter_entity_mentions` / `beat_sheets` 在真机 DB 中仍为 0 行；同章埋设与消费匹配偶发误标（Ch3《周守拙》同章即标 `consumed`）及 `subtext_entries` 与 `foreshadows` 偶发双写重复。
   - **多服务商与真实 LLM 返工对比**：OpenAI / Anthropic 等多服务商真机密钥回归尚未实跑；本轮 Ch3 已完成写章对比，后续可再在 Ch3 上实走一轮 LLM 触发的 L1/L2 返工并对比重复句（`“编号无误，印已补。”`）消除效果。
   - **路径编码与收尾细节**：`plotpilot_client.dart` 仍有少数早期写路径（如 `updateNovel` / `addForeshadow`）使用 `$novelId` 而非 `${_enc(novelId)}`；`__cangjie_rework_probe__` 等更早测试遗留的 `chapter_evolution_snapshots` 脏行可按需清理；手机端需手动点一次设置页「去豁免」确认 HyperOS 电池优化白名单；当前工作区尚未提交 git commit。

---

## 5. 延后 / 后续可选工程优化项

- **安全存储**：API Key 目前仍存于 `SharedPreferences`（已通过 `android:allowBackup="false"` 降低备份泄露风险）；后续可引入 `flutter_secure_storage` 迁至 Android Keystore。
- **PlotPilot 内核边界**：`auto_approve_mode=True` 在 AI 调用进入 `failed`/`cancelled`/`blocked` 时的自动停机/解阻、`replay_from` 仅标 `stale` 而非重建演进与图谱、`rollback_to_snapshot` 孤儿表清理、`autopilot_routes` `/start`/`/resume` 在 DB 失败时仍返回 200、`QueryService` 0-based `current_act` 章号换算。
- **跨端一致性与性能**：`commitBlueprintPlan` 仍为多步 HTTP 顺序写入（非服务端原子事务）；会话仍以整块 JSON 存 `SharedPreferences`；`HomeShell` 大范围 `AnimatedBuilder` 拆分；不同服务商下同名裸模型 ID 冲突；`triggerReplayFromChapter` 占位入口与窄屏 `Row` 触控区细节；Release 构建签名配置。
