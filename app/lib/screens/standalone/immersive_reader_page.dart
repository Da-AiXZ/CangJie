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
            IconButton(
              icon: const Icon(Icons.ios_share_rounded,
                  size: 20, color: CangjieColors.t1),
              onPressed: () {
                if (ch.bodyText.trim().isEmpty) {
                  c.showToast('本章暂无正文可导出');
                  return;
                }
                SharePlus.instance.share(
                  ShareParams(
                    text: '# ${ch.title}\n\n${ch.bodyText}',
                    subject: ch.title,
                  ),
                );
              },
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
                          const SizedBox(height: 8),
                          Text(
                            '目标：${ch.goal}',
                            style: const TextStyle(
                                fontSize: 12,
                                height: 1.5,
                                color: CangjieColors.t2),
                          ),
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
                                c.toggleAutopilot();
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
    final editCtrl = TextEditingController(text: paragraphs[pIndex]);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          16,
          18,
          18 + MediaQuery.viewInsetsOf(ctx).bottom,
        ),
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
              controller: editCtrl,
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
                updated[pIndex] = editCtrl.text.trim();
                c.applyChapterContentEdit(ch.number, updated.join('\n\n'));
                Navigator.pop(ctx);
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
                Navigator.pop(ctx);
                Navigator.pop(context);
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
      ),
    );
  }
}
