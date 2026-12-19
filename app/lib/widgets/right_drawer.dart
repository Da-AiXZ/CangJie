import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../models/cangjie_models.dart';
import '../screens/standalone/bible_cast_page.dart';
import '../screens/standalone/blueprint_dag_page.dart';
import '../screens/standalone/foreshadow_kg_page.dart';
import '../screens/standalone/immersive_reader_page.dart';
import '../screens/standalone/pipeline_snapshots_page.dart';
import '../screens/standalone/plan_blueprint_page.dart';
import '../services/cangjie_controller.dart';
import '../theme/cangjie_tokens.dart';
import 'fold_box.dart';

/// Redesigned AI-Agent-centric Right Drawer (88% width) fusing PlotPilot.
/// Shows immediate high-signal telemetry, inbox alerts, chapter preview, and
/// action cards that open standalone deep pages.
class RightDrawerPanel extends StatefulWidget {
  final CangjieController controller;

  const RightDrawerPanel({super.key, required this.controller});

  @override
  State<RightDrawerPanel> createState() => _RightDrawerPanelState();
}

class _RightDrawerPanelState extends State<RightDrawerPanel> {
  bool _chapterCardOpen = false;

  void _openStandalone(Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final hb = c.heartbeat;
    final ch = c.activeChapter;
    final pending = c.pendingInbox;

    return Container(
      decoration: const BoxDecoration(
        color: CangjieColors.drawerRightBg,
        borderRadius: BorderRadius.horizontal(left: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(20, 22, 30, 0.16),
            blurRadius: 60,
            offset: Offset(-26, 0),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Header
          Padding(
            padding: EdgeInsets.fromLTRB(18, topPad + 10, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'PlotPilot 引擎台',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: CangjieColors.t1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: hb.state == EngineRunState.running
                                  ? CangjieColors.acc
                                  : hb.state == EngineRunState.pausedForReview
                                      ? const Color(0xFFE0A030)
                                      : CangjieColors.t3,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '${c.activeNovel.title} · ${c.activeNovel.subtitle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: CangjieColors.t3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                SpringTap(
                  onTap: c.closeDrawers,
                  pressedScale: 0.90,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: CangjieColors.fill,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: Color(0xFF63636E),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Single-page Agent card stack
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 22 + bottomPad),
              children: [
                if (c.latestPlanCard != null) ...[
                  _buildPlanDraftCard(c, c.latestPlanCard!),
                  const SizedBox(height: 10),
                ],
                _buildHeartbeatCard(c, hb),
                const SizedBox(height: 10),
                if (pending.isNotEmpty) ...[
                  _buildInboxCard(c, pending),
                  const SizedBox(height: 10),
                ],
                _buildChapterPreviewCard(c, ch),
                const SizedBox(height: 14),
                const Padding(
                  padding: EdgeInsets.only(left: 2, bottom: 8),
                  child: Text(
                    '内核深度管理（独立页面）',
                    style: TextStyle(fontSize: 11.5, color: CangjieColors.t3),
                  ),
                ),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 1.58,
                  children: [
                    _moduleButton(
                      icon: Icons.people_alt_outlined,
                      title: '设定与人物',
                      sub: '${c.worldDimensions.length} 维世界观 · ${c.characters.length} 人',
                      onTap: () => _openStandalone(
                        BibleAndCastPage(controller: c),
                      ),
                    ),
                    _moduleButton(
                      icon: Icons.account_tree_outlined,
                      title: '剧情蓝图 / DAG',
                      sub: '${c.storylines.length} 故事线 · 微节拍',
                      onTap: () => _openStandalone(
                        BlueprintDagPage(controller: c),
                      ),
                    ),
                    _moduleButton(
                      icon: Icons.hub_outlined,
                      title: '伏笔与图谱',
                      sub: '未收 ${c.foreshadows.where((f) => f.status == '未回收').length} · 断点 ${c.logicBreakpoints.length}',
                      onTap: () => _openStandalone(
                        ForeshadowKgPage(controller: c),
                      ),
                    ),
                    _moduleButton(
                      icon: Icons.history_toggle_off_rounded,
                      title: '流水线与快照',
                      sub: hb.plotPilotCacheHitRate > 0
                          ? '缓存 ${(hb.plotPilotCacheHitRate * 100).round()}% · ${c.snapshots.length} 快照'
                          : '${c.snapshots.length} 个快照',
                      onTap: () => _openStandalone(
                        PipelineSnapshotsPage(controller: c),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanDraftCard(CangjieController c, PlanCardAttachment card) {
    final isCommitting = c.committingPlanId == card.planId;
    return SpringTap(
      onTap: () => _openStandalone(PlanBlueprintPage(controller: c, card: card)),
      pressedScale: 0.985,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CangjieColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: card.committed
                ? CangjieColors.acc.withValues(alpha: 0.35)
                : CangjieColors.lineStrong,
          ),
          boxShadow: CangjieShadows.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 15,
                  color: card.committed ? CangjieColors.accText : CangjieColors.t1,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    card.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: CangjieColors.t1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                card.committed
                    ? StateChipBadge.done('已批准入库')
                    : StateChipBadge.warn('待批准入库'),
              ],
            ),
            if (card.summary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                card.summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: CangjieColors.t2,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Text(
                  '点击查看完整蓝图总览',
                  style: TextStyle(fontSize: 11.5, color: CangjieColors.t3),
                ),
                const Spacer(),
                if (!card.committed)
                  SpringTap(
                    onTap: isCommitting ? () {} : () => c.commitPlanCard(card),
                    pressedScale: 0.96,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD0522A),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        isCommitting ? '入库中…' : '一键入库',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeartbeatCard(CangjieController c, PlotPilotHeartbeat hb) {
    final isPausedReview = hb.state == EngineRunState.pausedForReview;
    final isRunning = hb.state == EngineRunState.running;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.line),
        boxShadow: CangjieShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '引擎实时心跳',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: CangjieColors.t1,
                ),
              ),
              const SizedBox(width: 8),
              isPausedReview
                  ? StateChipBadge.warn(hb.stageLabel)
                  : isRunning
                      ? StateChipBadge.done(hb.stageLabel)
                      : StateChipBadge(text: hb.stageLabel),
              const Spacer(),
              Text(
                '第 ${hb.activeChapterNumber} 章',
                style: const TextStyle(fontSize: 11.5, color: CangjieColors.t3),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  hb.currentStepLabel,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF2B2B33),
                  ),
                ),
              ),
              Text(
                '缓存 ${(hb.dshCacheHitRate * 100).round()}% / ${(hb.plotPilotCacheHitRate * 100).round()}%',
                style: const TextStyle(fontSize: 10.5, color: CangjieColors.accText),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: hb.totalSteps <= 0
                  ? 0.0
                  : (hb.currentStepIndex / hb.totalSteps).clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: const Color.fromRGBO(0, 0, 0, 0.06),
              valueColor: AlwaysStoppedAnimation<Color>(
                isPausedReview ? const Color(0xFFE0A030) : CangjieColors.acc,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hb.latestLog,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: CangjieColors.t2,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SpringTap(
                  onTap: isPausedReview ? c.resumeFromReview : c.toggleAutopilot,
                  pressedScale: 0.97,
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: CangjieColors.darkBtn,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      isPausedReview
                          ? (hb.reviewInvocationStatus == 'awaiting_acceptance' ||
                                  hb.reviewInvocationStatus == 'awaiting_commit'
                              ? '采纳并入库'
                              : '放行生成本章')
                          : isRunning
                              ? '暂停推进'
                              : '启动自动推进',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              if (isPausedReview && hb.reviewSessionId.isNotEmpty) ...[
                const SizedBox(width: 8),
                SpringTap(
                  onTap: () => _openInvocationPreviewSheet(context, c),
                  pressedScale: 0.97,
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF5E6),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: const Color.fromRGBO(224, 160, 48, 0.4),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      '看产物',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF8A5A00),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () =>
                    c.togglePreWriteReviewGate(!c.routing.preWriteReviewGate),
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: c.routing.preWriteReviewGate
                        ? CangjieColors.accBg
                        : CangjieColors.fill,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        c.routing.preWriteReviewGate
                            ? Icons.verified_user_rounded
                            : Icons.verified_user_outlined,
                        size: 14,
                        color: c.routing.preWriteReviewGate
                            ? CangjieColors.accText
                            : CangjieColors.t2,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '章前审阅门',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: c.routing.preWriteReviewGate
                              ? CangjieColors.accText
                              : CangjieColors.t2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openInvocationPreviewSheet(
    BuildContext context,
    CangjieController c,
  ) async {
    Map<String, dynamic> detail;
    try {
      detail = await c.inspectActiveInvocation();
    } catch (e) {
      c.showToast('获取产物失败：$e');
      return;
    }
    if (!context.mounted) return;
    final sess =
        (detail['session'] as Map?)?.cast<String, dynamic>() ?? const {};
    final att =
        (detail['attempt'] as Map?)?.cast<String, dynamic>() ?? const {};
    final status = (sess['status'] ?? c.heartbeat.reviewInvocationStatus).toString();
    final op = (sess['operation'] ?? c.heartbeat.reviewOperation).toString();
    final content = (att['content'] ?? '').toString().trim();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '引擎产物审阅 · $op',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: CangjieColors.t1,
                        ),
                      ),
                    ),
                    StateChipBadge.warn(status),
                  ],
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: SingleChildScrollView(
                    child: Text(
                      content.isNotEmpty
                          ? content
                          : '当前处于 $status 状态（尚无生成正文，点下方「放行生成」继续）。',
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.65,
                        color: CangjieColors.t1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (status == 'awaiting_acceptance')
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            unawaited(c.rejectActiveReview());
                          },
                          child: const Text('驳回停机'),
                        ),
                      ),
                    if (status == 'awaiting_acceptance') const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CangjieColors.darkBtn,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          c.resumeFromReview();
                        },
                        child: Text(
                          status == 'awaiting_acceptance' ||
                                  status == 'awaiting_commit'
                              ? '采纳并写入正史'
                              : '放行生成',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInboxCard(CangjieController c, List<AgentInboxItem> pending) {
    final top = pending.first;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color.fromRGBO(224, 160, 48, 0.35)),
        boxShadow: CangjieShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active_outlined,
                size: 15,
                color: CangjieColors.warnText,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Agent 待办 (${pending.length})',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: CangjieColors.t1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            top.title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: CangjieColors.t1,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            top.detail,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              height: 1.5,
              color: CangjieColors.t2,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SpringTap(
                  onTap: () => c.resolveInboxApprove(top.id),
                  child: Container(
                    height: 34,
                    decoration: BoxDecoration(
                      color: CangjieColors.accBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      top.primaryLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CangjieColors.accText,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SpringTap(
                  onTap: () => c.delegateInboxToChat(top),
                  child: Container(
                    height: 34,
                    decoration: BoxDecoration(
                      color: CangjieColors.fill,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      '交由对话 AI 修正',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: CangjieColors.t1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildChapterPreviewCard(CangjieController c, ChapterItem? ch) {
    if (ch == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CangjieColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: CangjieColors.line),
          boxShadow: CangjieShadows.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Text(
                  '当前章节预览',
                  style: TextStyle(fontSize: 11, color: CangjieColors.t3),
                ),
                Spacer(),
                StateChipBadge(text: '待开篇'),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '当前小说暂无章节正文',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: CangjieColors.t1,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '可先在左侧与 AI 梳理大纲和设定，或待 PlotPilot 生成章节后在此查看与跳转纠偏。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: CangjieColors.t2,
              ),
            ),
          ],
        ),
      );
    }

    final preview = ch.bodyText.trim().isEmpty
        ? '本章尚未生成正文，可在上方放行 PlotPilot 或回前台讨论修改微节拍后再生成。'
        : ch.bodyText.split('\n\n').take(2).join('\n\n');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.line),
        boxShadow: CangjieShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                ch.volumeLabel,
                style: const TextStyle(fontSize: 11, color: CangjieColors.t3),
              ),
              const SizedBox(width: 8),
              StateChipBadge(text: ch.statusLabel),
              const Spacer(),
              Text(
                ch.wordCount > 0 ? '${ch.wordCount} 字' : '待落笔',
                style: const TextStyle(fontSize: 11, color: CangjieColors.t3),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            ch.title,
            style: const TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w700,
              color: CangjieColors.t1,
            ),
          ),
          const SizedBox(height: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _chapterCardOpen = !_chapterCardOpen),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFF6F6F8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Text(
                    '本章卡',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF4B4B56),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '目标 · 冲突 · 钩子',
                      style: TextStyle(fontSize: 11, color: Color(0xFFA9A9B4)),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _chapterCardOpen ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 300),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: Color(0xFFB6B6C1),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SmoothFold(
            open: _chapterCardOpen,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _kv('目标', ch.goal),
                  _kv('冲突', ch.conflict),
                  _kv('钩子', ch.hook),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            preview,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: cangjieSerifStyle(
              fontSize: 14,
              height: 1.8,
              color: const Color(0xFF2C2C34),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _miniNavBtn(
                Icons.chevron_left_rounded,
                c.activeChapterIndex > 0 ? () => c.goChapter(-1) : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  '${ch.number.toString().padLeft(2, '0')}/${c.chapters.length}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: CangjieColors.t2,
                  ),
                ),
              ),
              _miniNavBtn(
                Icons.chevron_right_rounded,
                c.activeChapterIndex < c.chapters.length - 1
                    ? () => c.goChapter(1)
                    : null,
              ),
              const Spacer(),
              SpringTap(
                onTap: () => c.addReference(
                  RefAttachment(
                    id: 'ch_${ch.number}',
                    label: '第${ch.number.toString().padLeft(2, '0')}章 · ${ch.title}',
                    kind: 'chapter',
                    payload: ch.bodyText,
                  ),
                ),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: CangjieColors.fill,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '引用吐槽',
                    style: TextStyle(fontSize: 12, color: CangjieColors.t1),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SpringTap(
                onTap: () => _openStandalone(
                  ImmersiveReaderPage(controller: c),
                ),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: CangjieColors.darkBtn,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '全屏阅读',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 10.5, color: Color(0xFFA5A5B0))),
          Text(
            v,
            style: const TextStyle(
              fontSize: 12,
              height: 1.55,
              color: Color(0xFF3D3D47),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniNavBtn(IconData icon, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: CangjieColors.fill,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          size: 18,
          color: onTap != null ? CangjieColors.t1 : CangjieColors.t3,
        ),
      ),
    );
  }

  Widget _moduleButton({
    required IconData icon,
    required String title,
    required String sub,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      onTap: onTap,
      pressedScale: 0.965,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: CangjieColors.surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: CangjieColors.line),
          boxShadow: CangjieShadows.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 17, color: CangjieColors.t1),
                ),
                const Icon(
                  Icons.arrow_outward_rounded,
                  size: 14,
                  color: CangjieColors.t3,
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: CangjieColors.t1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: CangjieColors.t3),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
