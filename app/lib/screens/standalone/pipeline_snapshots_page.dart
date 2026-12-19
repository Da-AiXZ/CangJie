import 'package:material_ui/material_ui.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';
import 'standalone_scaffold.dart';

/// Standalone Page 4: BaseStoryPipeline 10-step status, KV Cache metrics,
/// Decision/Rejection Ledger & Snapshot Rollback / Evolution Replay.
class PipelineSnapshotsPage extends StatelessWidget {
  final CangjieController controller;

  const PipelineSnapshotsPage({super.key, required this.controller});

  static String _formatSnapshotTime(String raw) {
    final dt = DateTime.tryParse(raw.trim());
    if (dt == null) return raw;
    final l = dt.toLocal();
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${p2(l.month)}-${p2(l.day)} ${p2(l.hour)}:${p2(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final hb = c.heartbeat;
        final ledger = c.decisionLedger;

        return StandalonePageScaffold(
          title: '流水线与快照回滚',
          subtitle: '${c.activeNovel.title} · 十步管线 / 缓存 / 账本 / 快照',
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              // Cache & LCM Telemetry Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: CangjieColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '工程运行指标',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _metricTile(
                          'dsh 前缀缓存命中',
                          '${(hb.dshCacheHitRate * 100).round()}%',
                          CangjieColors.accText,
                        ),
                        const SizedBox(width: 8),
                        _metricTile(
                          'PlotPilot 缓存',
                          '${(hb.plotPilotCacheHitRate * 100).round()}%',
                          CangjieColors.t1,
                        ),
                        const SizedBox(width: 8),
                        _metricTile(
                          'LCM Fresh Tail',
                          c.routing.lcmEnabled ? '保护中' : '已关闭',
                          CangjieColors.accText,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // 10-Step BaseStoryPipeline
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'BaseStoryPipeline 十步管线',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: CangjieColors.line),
                ),
                child: hb.steps.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(6),
                        child: Text(
                          '当前小说尚未启动十步推进管线',
                          style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                        ),
                      )
                    : Column(
                        children: hb.steps.map((s) {
                    final isDone = s.status == 'done';
                    final isActive = s.status == 'active';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: isDone
                                  ? CangjieColors.accBg
                                  : isActive
                                      ? CangjieColors.warnBg
                                      : CangjieColors.fill,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: isDone
                                ? const Icon(Icons.check_rounded,
                                    size: 13, color: CangjieColors.accText)
                                : Text(
                                    '${s.index}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isActive
                                          ? CangjieColors.warnText
                                          : CangjieColors.t3,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.name,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: isActive
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: CangjieColors.t1,
                                  ),
                                ),
                                if (s.detail.isNotEmpty)
                                  Text(
                                    s.detail,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: CangjieColors.t3,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (isActive) StateChipBadge.warn('当前'),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),

              // Cross-session Decision & Rejection Ledger (Lossless-claw companion)
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '跨会话《推进进度与否决账本》(防遗忘与防重复推荐)',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: CangjieColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '正在迭代的未定稿进度',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: CangjieColors.accText),
                    ),
                    const SizedBox(height: 4),
                    for (final item in ledger.activeIterations)
                      Text('• $item',
                          style: const TextStyle(fontSize: 12.5, height: 1.55)),
                    if (ledger.activeIterations.isEmpty)
                      const Text(
                        '暂无推进中的未定稿议题',
                        style: TextStyle(fontSize: 12, color: CangjieColors.t3),
                      ),
                    const SizedBox(height: 10),
                    const Text(
                      '已否决方案与原因（换对话绝不重提）',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: CangjieColors.warnText),
                    ),
                    const SizedBox(height: 4),
                    if (ledger.rejectedOptions.isEmpty)
                      const Text(
                        '暂无已记录的否决条目',
                        style: TextStyle(fontSize: 12, color: CangjieColors.t3),
                      ),
                    for (final rej in ledger.rejectedOptions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '✕ ${rej.key}（原因：${rej.value}）',
                          style: const TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: CangjieColors.t2,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Snapshots & Rollback
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '保护快照与演化重演（防污染回滚）',
                      style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                    ),
                    TextButton.icon(
                      onPressed: () => c.createManualSnapshot(),
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 15),
                      label: const Text('创建快照', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
              if (c.snapshots.isEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无保护快照',
                    style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                  ),
                ),
              for (final snap in c.snapshots)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              snap.label,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            _formatSnapshotTime(snap.timestamp),
                            style: const TextStyle(
                                fontSize: 11, color: CangjieColors.t3),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('确认回滚快照？'),
                                  content: Text(
                                    '即将回滚至「${snap.label}」（第 ${snap.chapterNumber} 章），该节点之后的章节与进度可能被清理。',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, false),
                                      child: const Text('取消'),
                                    ),
                                    ElevatedButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: CangjieColors.darkBtn,
                                        foregroundColor: Colors.white,
                                      ),
                                      child: const Text('确认回滚'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed == true) {
                                c.rollbackToSnapshot(snap);
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: CangjieColors.t1,
                              side: const BorderSide(
                                  color: CangjieColors.lineStrong),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            child: const Text('回滚到此快照',
                                style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: () =>
                                c.triggerReplayFromChapter(snap.chapterNumber),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: CangjieColors.darkBtn,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            child: Text('从第 ${snap.chapterNumber} 章重演',
                                style: const TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 12),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 6),
                child: Text(
                  'Autopilot 实时日志流',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF14141A),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: c.autopilotLogs.isEmpty
                    ? const Text(
                        '[idle] 当前小说暂无运行时日志',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          height: 1.5,
                          color: Color(0xFF8A8A98),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: c.autopilotLogs
                            .take(10)
                            .map(
                              (log) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  log,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    height: 1.5,
                                    color: Color(0xFFD4D4DD),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _metricTile(String label, String val, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: CangjieColors.bg,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: CangjieColors.t3),
            ),
            const SizedBox(height: 4),
            Text(
              val,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
