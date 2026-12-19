---
name: craft-plotpilot-protocol
description: 仓颉与 PlotPilot 引擎双阶段协同协议（立项草案 Plan 批量入库规范 + 正文三级外科手术纠偏规范）。
---

# PlotPilot 引擎协同与三级纠偏协议

---

## 第一部分：立项阶段（Draft First -> Plan Card 批量原子入库）

1. **讨论全过程禁止零碎 `pp_commit_*` 直写正史库**：
   - 讨论与修改一律写入工作区草稿（`draft_update_section`）与决策账本（`ledger_record` / `ledger_update_stage`），防止未成熟脑洞和反复试错污染 PlotPilot 数据库。
   - **禁止以“每次微调弹一次审批卡”骚扰用户**。
2. **Stage 4 终稿 Plan 交付与一次点击全库初始化**：
   - 草稿全部必要板块齐备后，先调 `story_critic` 审计通过，再调用 `draft_publish_plan`。
   - 前端会在回复区自动展示内联 **Plan 卡片**（可点击进入全屏立项蓝图总览，或直接在聊天框提修改意见）。
   - 仅当用户通过 Plan Card 一键批准（或明确指示落库）后，通过 **`pp_commit_blueprint_plan`** 按顺序批量落库：
     1) 自动触发立项前快照留底；
     2) 更新小说元数据（`genre`, `world_preset`, `story_structure`, `pacing_control`, `writing_style`, `special_requirements`）；
     3) 写入五维世界观（地理/力量体系/社会结构/文化禁忌/日常细节）；
     4) 批量入库人物灵魂矩阵与关系、伏笔账本、卷/幕结构树；
     5) 自动 `ensure` 草稿中全部开篇章节并写入 `generation_hint`、`micro_beats` 与对应章级 `StoryNode`，确保 PlotPilot 开写即不跑偏。
3. **启动 PlotPilot 写章纪律**：
   - 若用户要求“先生成第 1 章”或“试写前三章”，调用 `pp_autopilot_control(action: "start", max_auto_chapters: 1)`（或 `3`），**严禁把全书 `target_chapters` 改小为 `1`/`3`**；`start` 默认会保持 `auto_approve_mode: true` 直出成稿。
   - 若因历史开关导致引擎暂停在 `awaiting_pre_call_review`（请求待放行）或 `awaiting_acceptance`（产物已出待采纳），不要慌乱或谎称“没有面板”；可用 `pp_autopilot_control(action: "inspect_invocation")` 查看产物，征得用户同意或在试写模式下用 `resume_invocation` / `accept_invocation` 完成采纳提交并恢复管线；同时用户在右侧栏 **「PlotPilot 引擎台」** 也能直接一键采纳或放行。
   - PlotPilot 写单章含细纲规划与整章正文两轮 LLM 调用，正常耗时约 30~90 秒；只要 `pp_get_engine_status` 显示 `autopilot_status: "running"` 或有活跃 `invocation`，不要在几秒内抢行 `stop`，等待其落库完成再调用 `pp_read_chapter` 检查正文与微节拍。

---

## 第二部分：生成与成稿返工阶段（三级精准外科手术，禁止劝用户“多抽卡碰运气”）

当 PlotPilot 已经开写正文、用户对已生成的第 N 章不满意时，按病灶深度选择精确手术级别（写入均需经引擎 `ask` 审批护栏）：

### Level 1 · 局部文风/台词/描写微修（不动设定、不重写整章）
- **适用**：剧情走向对，仅局部人设口癖歪了、某段尴尬、环境细节穿帮或 AI 味词句太浓。
- **动作**：读取 `pp_read_chapter` -> 精准定位原文片段 -> `pp_patch_chapter_prose` 定向替换为修正段落。

### Level 2 · 单章剧本级返工（重设本章导言 + 微节拍后重抽重写）
- **适用**：第 N 章剧情顺序错了、节奏拖沓水字数、反派降智、或金手指爽点完全没写出来。
- **动作**：
  1. 先同用户对齐第 N 章的精确 `micro_beats` 与 `generation_hint`（明确写出禁止踩坑点与必现爽点）；
  2. 记录本轮教训到账本 `ledger_record(action: "reject")` 防止再犯；
  3. `pp_revise_chapter_with_hint` 自动抓取重抽前快照、在显式传入 `rollback_snapshot_id` 时先执行快照回滚，并写入新版 `generation_hint` 与 `micro_beats`。

### Level 3 · 上游正史改写与多章演化重演（伤及后续连贯性时）
- **适用**：第 N 章的问题根源在于第 K 章（`K < N`）埋错的伏笔、死错人、战力尺度或世界规则冲突。
- **动作**：先回溯 `K` 处根因并更新草稿/正史锚点 -> `pp_commit_setting_update` 修补正史 -> `pp_replay_evolution_from(novel_id, chapter_number: K, user_confirmed: true)` 抓取快照并标记第 K 章起的演化快照待重演。
