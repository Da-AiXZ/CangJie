import 'package:material_ui/material_ui.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';
import 'standalone_scaffold.dart';

/// Standalone Page 3: Foreshadow Ledger, Knowledge Graph Triples & Logic Breakpoints.
class ForeshadowKgPage extends StatefulWidget {
  final CangjieController controller;

  const ForeshadowKgPage({super.key, required this.controller});

  @override
  State<ForeshadowKgPage> createState() => _ForeshadowKgPageState();
}

class _ForeshadowKgPageState extends State<ForeshadowKgPage> {
  String _filter = '全部';

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final filtered = _filter == '全部'
            ? c.foreshadows
            : c.foreshadows.where((f) => f.status == _filter).toList();

        return StandalonePageScaffold(
          title: '伏笔账与知识图谱',
          subtitle: '${c.activeNovel.title} · 伏笔追踪 / 三元组 / 逻辑断点',
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              // Breakpoints section
              if (c.logicBreakpoints.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '逻辑断点扫描（Macro Refactor）',
                    style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                  ),
                ),
                for (final bp in c.logicBreakpoints)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: CangjieColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color.fromRGBO(224, 160, 48, 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            StateChipBadge.warn('风险 ${bp.severity}'),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                bp.title,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Text(
                              'Ch.${bp.chapterNumber}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: CangjieColors.t3,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          bp.description,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.55,
                            color: CangjieColors.t2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        buildAssignAiButton(
                          context: context,
                          controller: c,
                          ref: RefAttachment(
                            id: bp.id,
                            label: bp.title,
                            kind: 'breakpoint',
                            payload: bp.description,
                          ),
                          prompt: '请修复逻辑断点「${bp.title}」：${bp.description}',
                          label: '指派对话 AI 修复此漏洞',
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
              ],

              // Foreshadow Ledger
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${c.foreshadows.length} 条伏笔',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CangjieColors.t2,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: ['全部', '未回收', '已埋', '已回收']
                        .map(
                          (f) => GestureDetector(
                            onTap: () => setState(() => _filter = f),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: _filter == f
                                    ? CangjieColors.darkBtn
                                    : CangjieColors.fill,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                f,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: _filter == f
                                      ? Colors.white
                                      : CangjieColors.t2,
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: CangjieColors.line),
                ),
                child: filtered.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          '当前筛选条件下暂无伏笔条目',
                          style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                        ),
                      )
                    : Column(
                        children: filtered.map((fs) {
                    return ListTile(
                      onTap: () => _showForeshadowSheet(context, c, fs),
                      leading: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: CangjieColors.bg,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: CangjieColors.line),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          fs.glyph,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF4B4B56),
                          ),
                        ),
                      ),
                      title: Text(
                        fs.title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        fs.subtitle,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF9C9CA7),
                        ),
                      ),
                      trailing: fs.status == '未回收'
                          ? StateChipBadge.warn(fs.status)
                          : fs.status == '已回收'
                              ? StateChipBadge.done(fs.status)
                              : StateChipBadge(text: fs.status),
                    );
                  }).toList(),
                ),
              ),

              const SizedBox(height: 16),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '知识图谱三元组 (Subject · Relation · Object)',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              if (c.knowledgeTriples.isEmpty)
                Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无知识图谱三元组记录。',
                    style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                  ),
                ),
              for (final kg in c.knowledgeTriples)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '(${kg.subject}, ${kg.relation}, ${kg.object})',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: CangjieColors.t1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      kg.confirmed
                          ? StateChipBadge.done('Ch.${kg.chapterNumber}')
                          : StateChipBadge.warn('待核'),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _showForeshadowSheet(
    BuildContext context,
    CangjieController c,
    ForeshadowItem fs,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    fs.title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  StateChipBadge(text: fs.status),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                fs.subtitle,
                style: const TextStyle(fontSize: 12, color: CangjieColors.t3),
              ),
              const SizedBox(height: 10),
              Text(
                fs.detail,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.6,
                  color: CangjieColors.t1,
                ),
              ),
              const SizedBox(height: 14),
              buildAssignAiButton(
                context: context,
                controller: c,
                ref: RefAttachment(
                  id: fs.id,
                  label: '伏笔 · ${fs.title}',
                  kind: 'foreshadow',
                  payload: fs.detail,
                ),
                prompt: '针对伏笔「${fs.title}」（${fs.subtitle}），帮我设计最合理的回收章节与微节拍铺垫。',
                label: '让 AI 规划伏笔回收方案',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
