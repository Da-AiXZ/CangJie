import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';
import 'standalone_scaffold.dart';

/// Standalone Page 5: Full-screen immersive serif reader with tap-to-critique
/// tiered PlotPilot correction (Level 1 patch / Level 2 rollback+hint / Quote).
class ImmersiveReaderPage extends StatelessWidget {
  final CangjieController controller;

  const ImmersiveReaderPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final ch = c.activeChapter;
        if (ch == null) {
          return StandalonePageScaffold(
            title: '沉浸阅读器',
            subtitle: c.activeNovel.title,
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '当前小说尚未生成章节正文。\n可回到前台与仓颉讨论大纲，或在右侧栏启动 PlotPilot 生成首章。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.6,
                    color: CangjieColors.t2,
                  ),
                ),
              ),
            ),
          );
        }
        final paragraphs = ch.bodyText
            .split('\n\n')
            .where((p) => p.trim().isNotEmpty)
            .toList();

        return StandalonePageScaffold(
          title: ch.title,
          subtitle: '${ch.volumeLabel} · ${ch.auditSummary}',
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.ios_share_rounded,
                  size: 20, color: CangjieColors.t1),
              tooltip: '导出',
              onSelected: (value) async {
                try {
                  if (value == 'chapter') {
                    if (ch.bodyText.trim().isEmpty) {
                      c.showToast('本章暂无正文可导出');
                      return;
                    }
                    await SharePlus.instance.share(
                      ShareParams(
                        text: '# ${ch.title}\n\n${ch.bodyText}',
                        subject: ch.title,
                      ),
                    );
                  } else if (value == 'book') {
                    final written = c.chapters
                        .where((x) => x.bodyText.trim().isNotEmpty)
                        .toList();
                    if (written.isEmpty) {
                      c.showToast('本书暂无已生成正文可导出');
                      return;
                    }
                    final buf = StringBuffer('# ${c.activeNovel.title}\n\n');
                    for (final item in written) {
                      buf.writeln('## 第${item.number}章 ${item.title}\n');
                      buf.writeln(item.bodyText.trim());
                      buf.writeln('\n');
                    }
                    await SharePlus.instance.share(
                      ShareParams(
                        text: buf.toString(),
                        subject: c.activeNovel.title,
                      ),
                    );
                  }
                } catch (_) {
                  c.showToast('导出失败，请重试');
                }
              },
              itemBuilder: (ctx) => const [
                PopupMenuItem(value: 'chapter', child: Text('导出本章 (Markdown)')),
                PopupMenuItem(value: 'book', child: Text('导出全书 (Markdown)')),
              ],
            ),
          ],
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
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
                              StateChipBadge(text: ch.statusLabel),
                              const SizedBox(width: 8),
                              Text(
                                '${ch.wordCount} 字',
                                style: const TextStyle(
                                    fontSize: 11.5, color: CangjieColors.t3),
                              ),
                              const Spacer(),
                              const Text(
                                '轻触任意段落可定向纠偏',
                                style: TextStyle(
                                    fontSize: 11, color: CangjieColors.accText),
                              ),
                            ],
                          ),
                          if (ch.goal.trim().isNotEmpty ||
                              ch.generationHint.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              ch.goal.trim().isNotEmpty
                                  ? '目标：${ch.goal}'
                                  : '约束：${ch.generationHint}',
                              style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: CangjieColors.t2),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (paragraphs.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 34),
                        decoration: BoxDecoration(
                          color: CangjieColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: CangjieColors.line),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              '这一章还没有正文',
                              style: TextStyle(
                                  fontSize: 15.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              '它在结构蓝图里，微节拍已就绪。可以直接交给 PlotPilot 生成或回对话微调后再落笔。',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.65,
                                  color: CangjieColors.t2),
                            ),
                            const SizedBox(height: 16),
                            SpringTap(
                              onTap: () {
                                Navigator.pop(context);
                                c.startAutopilotForChapter(ch.number);
                              },
                              child: Container(
                                height: 42,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 20),
                                decoration: BoxDecoration(
                                  color: CangjieColors.darkBtn,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  '让 PlotPilot 生成这一章',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.fromLTRB(18, 22, 18, 24),
                        decoration: BoxDecoration(
                          color: CangjieColors.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: CangjieColors.lineSoft),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var idx = 0; idx < paragraphs.length; idx++)
                              GestureDetector(
                                onTap: () => _openParagraphActionSheet(
                                  context,
                                  c,
                                  ch,
                                  idx,
                                  paragraphs,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: Text(
                                    '　　${paragraphs[idx]}',
                                    style: cangjieSerifStyle(),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: const BoxDecoration(
                    color: CangjieColors.bg,
                    border:
                        Border(top: BorderSide(color: CangjieColors.lineSoft)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      OutlinedButton(
                        onPressed: c.activeChapterIndex > 0
                            ? () => c.goChapter(-1)
                            : null,
                        child: const Text('‹ 上一章'),
                      ),
                      Text(
                        '${ch.number.toString().padLeft(2, '0')} / ${c.chapters.length}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      OutlinedButton(
                        onPressed:
                            c.activeChapterIndex < c.chapters.length - 1
                                ? () => c.goChapter(1)
                                : null,
                        child: const Text('下一章 ›'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openParagraphActionSheet(
    BuildContext context,
    CangjieController c,
    ChapterItem ch,
    int pIndex,
    List<String> paragraphs,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _ParagraphEditSheet(
        parentContext: context,
        controller: c,
        chapter: ch,
        pIndex: pIndex,
        paragraphs: paragraphs,
      ),
    );
  }
}

class _ParagraphEditSheet extends StatefulWidget {
  final BuildContext parentContext;
  final CangjieController controller;
  final ChapterItem chapter;
  final int pIndex;
  final List<String> paragraphs;

  const _ParagraphEditSheet({
    required this.parentContext,
    required this.controller,
    required this.chapter,
    required this.pIndex,
    required this.paragraphs,
  });

  @override
  State<_ParagraphEditSheet> createState() => _ParagraphEditSheetState();
}

class _ParagraphEditSheetState extends State<_ParagraphEditSheet> {
  late final TextEditingController _editCtrl;

  @override
  void initState() {
    super.initState();
    _editCtrl = TextEditingController(text: widget.paragraphs[widget.pIndex]);
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ch = widget.chapter;
    final pIndex = widget.pIndex;
    final paragraphs = widget.paragraphs;
    final viewBottom = MediaQuery.viewInsetsOf(context).bottom;
    final safeBottom = viewBottom > 0 ? 0.0 : MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + viewBottom + safeBottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '第 ${ch.number} 章 · 第 ${pIndex + 1} 段纠偏',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _editCtrl,
            maxLines: 4,
            style: cangjieSerifStyle(fontSize: 14.5, height: 1.75),
            decoration: InputDecoration(
              filled: true,
              fillColor: CangjieColors.inputSurface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () {
              final updated = List<String>.from(paragraphs);
              updated[pIndex] = _editCtrl.text.trim();
              final joined = updated.where((p) => p.isNotEmpty).join('\n\n');
              c.applyChapterContentEdit(ch.number, joined);
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: CangjieColors.darkBtn,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Level 1 · 直接保存本段并重算章后索引'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () {
              if (c.isSending) {
                c.showToast('当前回复仍在生成中，请等待完成或先停止后再发送');
                return;
              }
              Navigator.pop(context);
              Navigator.of(widget.parentContext).popUntil((r) => r.isFirst);
              c.addReference(
                RefAttachment(
                  id: 'para_${ch.number}_$pIndex',
                  label: '第${ch.number}章第${pIndex + 1}段',
                  kind: 'passage',
                  payload: paragraphs[pIndex],
                ),
                closeRight: true,
              );
              c.sendMessage(
                '我对第 ${ch.number} 章这一段不满意：「${paragraphs[pIndex]}」。请诊断原因并帮我调度 PlotPilot 定向纠偏（修补或回滚重跑）。',
              );
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: CangjieColors.t1,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('引用这段回对话，让 AI 调度引擎纠偏'),
          ),
        ],
      ),
    );
  }
}
