import 'package:material_ui/material_ui.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import 'standalone_scaffold.dart';

/// Standalone Page 1: Story Bible (5D worldbuilding) & Character Roster.
class BibleAndCastPage extends StatelessWidget {
  final CangjieController controller;

  const BibleAndCastPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return StandalonePageScaffold(
          title: '设定与人物',
          subtitle: '${c.activeNovel.title} · Story Bible 正史库',
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '角色阵容与声线边界',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              if (c.characters.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无角色卡。与前台对话敲定核心角色后，将随 PlotPilot 状态同步到此。',
                    style: TextStyle(fontSize: 12.5, height: 1.55, color: CangjieColors.t2),
                  ),
                )
              else
                GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: c.characters.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 1.05,
                ),
                itemBuilder: (context, idx) {
                  final ch = c.characters[idx];
                  return GestureDetector(
                    onTap: () => _showCharacterDetail(context, c, ch),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: CangjieColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: ch.isCurrentPov
                              ? const Color.fromRGBO(0, 0, 0, 0.20)
                              : CangjieColors.line,
                        ),
                        boxShadow: CangjieShadows.card,
                      ),
                      child: Stack(
                        children: [
                          if (ch.isCurrentPov)
                            Positioned(
                              top: 0,
                              right: 0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color.fromRGBO(0, 0, 0, 0.06),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  '当前',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    color: Color(0xFF3A3A44),
                                  ),
                                ),
                              ),
                            ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [ch.c1, ch.c2],
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  ch.name.isNotEmpty ? ch.name.substring(0, 1) : '角',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 9),
                              Text(
                                ch.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF12121A),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ch.roleSummary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF93939E),
                                ),
                              ),
                              const Spacer(),
                              Wrap(
                                spacing: 5,
                                children: ch.tags
                                    .map(
                                      (t) => Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: CangjieColors.fill,
                                          borderRadius:
                                              BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          t,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            color: Color(0xFF8A8A95),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '世界观五维契约（Story Bible）',
                  style: TextStyle(fontSize: 12, color: CangjieColors.t2),
                ),
              ),
              if (c.worldDimensions.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CangjieColors.line),
                  ),
                  child: const Text(
                    '当前小说暂无世界观五维契约记录。',
                    style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
                  ),
                ),
              for (final w in c.worldDimensions)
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
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${w.dimension} · ${w.fieldName}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: CangjieColors.t1,
                            ),
                          ),
                          GestureDetector(
                            onTap: () {
                              c.addReference(
                                RefAttachment(
                                  id: 'wb_${w.dimension}',
                                  label: '${w.dimension} · ${w.fieldName}',
                                  kind: 'world',
                                  payload: w.value,
                                ),
                                closeRight: true,
                              );
                              Navigator.of(context).pop();
                              c.sendMessage(
                                '我想调整世界观「${w.dimension} - ${w.fieldName}」，帮我检视现有设定并给出反套路加强建议。',
                              );
                            },
                            child: const Text(
                              '让 AI 改',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: CangjieColors.accText,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        w.value,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: Color(0xFF3A3A44),
                        ),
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

  void _showCharacterDetail(
    BuildContext context,
    CangjieController c,
    CharacterProfile ch,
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
              Text(
                '${ch.name} · ${ch.roleSummary}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              _detailRow('说话风格 / 声线锚点', ch.voiceStyle),
              _detailRow('当前心理与动机', ch.psycheState),
              _detailRow('POV 信息防火墙', ch.povBoundary),
              const SizedBox(height: 10),
              buildAssignAiButton(
                context: context,
                controller: c,
                ref: RefAttachment(
                  id: 'char_${ch.id}',
                  label: '${ch.name} · 人物卡',
                  kind: 'character',
                  payload: ch.voiceStyle,
                ),
                prompt: '帮我检视并优化「${ch.name}」的声线锚点与当前动机冲突，确认没问题再同步回 PlotPilot 人物库。',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 11, color: CangjieColors.t3)),
          const SizedBox(height: 2),
          Text(
            v,
            style: const TextStyle(fontSize: 13.5, height: 1.55, color: CangjieColors.t1),
          ),
        ],
      ),
    );
  }
}
