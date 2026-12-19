import 'package:material_ui/material_ui.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';
import 'standalone_scaffold.dart';

/// Standalone Page 2: Storyline DAG, Volume/Act Blueprint & Chapter Micro-beats/Hints.
class BlueprintDagPage extends StatelessWidget {
  final CangjieController controller;

  const BlueprintDagPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return StandalonePageScaffold(
          title: '剧情蓝图与 DAG',
          subtitle: '${c.activeNovel.title} · 故事线 / 微节拍 / Hint 约束',
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '故事线 DAG 分支总览',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              if (c.storylines.isEmpty)
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无故事线结构，可与仓颉讨论大纲后生成主/支线分支。',
                    style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                  ),
                ),
              for (final sl in c.storylines)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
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
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: sl.accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              sl.title,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          StateChipBadge(text: sl.chapterRange),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        sl.summary,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.55,
                          color: CangjieColors.t2,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '分章微节拍与生成硬约束（点击可微调或派给 AI 重排）',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              if (c.chapters.isEmpty)
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无分章与微节拍数据。',
                    style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                  ),
                ),
              for (final ch in c.chapters)
                Container(
                  margin: const EdgeInsets.only(bottom: 9),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '第 ${ch.number.toString().padLeft(2, '0')} 章 · ${ch.title}',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          StateChipBadge(text: ch.statusLabel),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (ch.generationHint.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: CangjieColors.accBg,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            'Hint 约束：${ch.generationHint}',
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: CangjieColors.accText,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      for (var i = 0; i < ch.microBeats.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${i + 1}. ${ch.microBeats[i]}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF3A3A44),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: () => _editHintDialog(context, c, ch),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: CangjieColors.t1,
                              side: const BorderSide(color: CangjieColors.lineStrong),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text('微调 Hint',
                                style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: buildAssignAiButton(
                              context: context,
                              controller: c,
                              ref: RefAttachment(
                                id: 'bp_ch_${ch.number}',
                                label: '第${ch.number}章大纲与节拍',
                                kind: 'blueprint',
                                payload: ch.generationHint,
                              ),
                              prompt:
                                  '帮我重新推演第 ${ch.number} 章《${ch.title}》的微节拍与 generation_hint，让冲突更紧凑后再交给 PlotPilot 重跑。',
                              label: '让 AI 重排本章节拍',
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
      },
    );
  }

  void _editHintDialog(
    BuildContext context,
    CangjieController c,
    ChapterItem ch,
  ) {
    showDialog(
      context: context,
      builder: (_) => _EditHintDialog(controller: c, chapter: ch),
    );
  }
}

class _EditHintDialog extends StatefulWidget {
  final CangjieController controller;
  final ChapterItem chapter;

  const _EditHintDialog({required this.controller, required this.chapter});

  @override
  State<_EditHintDialog> createState() => _EditHintDialogState();
}

class _EditHintDialogState extends State<_EditHintDialog> {
  late final TextEditingController _hintCtrl;

  @override
  void initState() {
    super.initState();
    _hintCtrl = TextEditingController(text: widget.chapter.generationHint);
  }

  @override
  void dispose() {
    _hintCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ch = widget.chapter;
    return AlertDialog(
      scrollable: true,
      title: Text('第 ${ch.number} 章生成约束 (Hint)'),
      content: TextField(
        controller: _hintCtrl,
        maxLines: 4,
        decoration: const InputDecoration(
          hintText: '输入直接注入 PlotPilot 上下文的硬约束…',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        ElevatedButton(
          onPressed: () {
            widget.controller.updateChapterConstraint(
              chapterNumber: ch.number,
              hint: _hintCtrl.text.trim(),
              beats: ch.microBeats,
            );
            Navigator.pop(context);
          },
          child: const Text('保存约束'),
        ),
      ],
    );
  }
}
