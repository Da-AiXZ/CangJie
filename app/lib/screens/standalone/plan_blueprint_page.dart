import 'package:material_ui/material_ui.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../services/plotpilot_client.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';
import 'standalone_scaffold.dart';

/// Full-screen Blueprint Plan inspection & one-tap batch commit page.
/// User can inspect all structured pre-writing decisions at a glance or
/// drop back to chat to revise any point without blocking the composer.
class PlanBlueprintPage extends StatelessWidget {
  final CangjieController controller;
  final PlanCardAttachment card;

  const PlanBlueprintPage({
    super.key,
    required this.controller,
    required this.card,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final draft = card.draftJson;
        final meta = (draft['novel_meta'] as Map?)?.cast<String, dynamic>() ?? const {};
        final ironRules = (draft['iron_rules'] as List?)?.whereType<Map>().toList() ?? const [];
        final world = PlotPilotClient.normalizeWorldbuildingDimensions(
          (draft['worldbuilding'] as Map?) ?? const {},
        );
        final characters = (draft['characters'] as List?)?.whereType<Map>().toList() ?? const [];
        final foreshadows = (draft['foreshadows'] as List?)?.whereType<Map>().toList() ?? const [];
        final structure = (draft['structure_nodes'] as List?)?.whereType<Map>().toList() ?? const [];
        final chapters = (draft['opening_chapters'] as List?)?.whereType<Map>().toList() ?? const [];
        final critic = (draft['critic_verdict'] as Map?)?.cast<String, dynamic>();
        final pending = (draft['pending_items'] as List?)?.map((e) => e.toString()).toList() ??
            card.pendingItems;
        final isCommitting = controller.committingPlanId == card.planId;

        return StandalonePageScaffold(
          title: card.title,
          subtitle: card.committed
              ? '已批准写入 PlotPilot 正史库${card.preSnapshotId != null ? ' · 快照 ${card.preSnapshotId}' : ''}'
              : '待批准终稿 · 可直接回对话发消息修改细节',
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    _buildSummaryBanner(card, critic),
                    const SizedBox(height: 12),
                    _sectionCard(
                      title: '1. 定位与核心契约',
                      children: [
                        _kvRow('题材 / 基调', '${meta['genre'] ?? '[待定]'} · ${meta['world_preset'] ?? '[待定]'}'),
                        _kvRow('核心创意', (meta['premise'] ?? '[待定]').toString()),
                        _kvRow('剧情结构', (meta['story_structure'] ?? '[待定]').toString()),
                        _kvRow('节奏把控', (meta['pacing_control'] ?? '[待定]').toString()),
                        _kvRow('文风要求', (meta['writing_style'] ?? '[待定]').toString()),
                        if ((meta['special_requirements'] ?? '').toString().trim().isNotEmpty)
                          _kvRow('特别约束', meta['special_requirements'].toString()),
                      ],
                    ),
                    if (ironRules.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '2. 用户核心铁律（最高优先级 · 绝不妥协削弱）',
                        highlightAccent: true,
                        children: [
                          for (final r in ironRules)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('• ',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: CangjieColors.accText)),
                                  Expanded(
                                    child: Text(
                                      '[${r['topic_key'] ?? 'iron'}] ${r['summary'] ?? ''}',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        height: 1.5,
                                        color: CangjieColors.t1,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (world.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '3. 五维世界观与运行法则',
                        children: [
                          for (final dim in world.entries)
                            if (dim.value.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 4, bottom: 4),
                                child: Text(
                                  _dimLabel(dim.key),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: CangjieColors.t1,
                                  ),
                                ),
                              ),
                              for (final f in dim.value.entries)
                                if (f.value.trim().isNotEmpty)
                                  _kvRow(f.key, f.value),
                            ],
                        ],
                      ),
                    ],
                    if (characters.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '4. 生态人物灵魂矩阵（${characters.length} 人）',
                        children: [
                          for (var i = 0; i < characters.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 18, color: CangjieColors.lineSoft),
                            _buildCharacterRow(characters[i].cast<String, dynamic>()),
                          ],
                        ],
                      ),
                    ],
                    if (structure.isNotEmpty || foreshadows.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '5. 卷结构与首期伏笔（${structure.length} 节点 / ${foreshadows.length} 伏笔）',
                        children: [
                          for (final s in structure)
                            _kvRow(
                              '${s['node_type'] == 'volume' ? '卷' : '幕'} ${s['number'] ?? ''}',
                              '${s['title'] ?? ''} — ${s['description'] ?? ''}',
                            ),
                          for (final f in foreshadows)
                            _kvRow(
                              '伏笔·第${f['chapter'] ?? 1}章',
                              (f['question'] ?? '').toString(),
                            ),
                        ],
                      ),
                    ],
                    if (chapters.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '6. 黄金前三章逐章导航与微节拍',
                        children: [
                          for (var i = 0; i < chapters.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 18, color: CangjieColors.lineSoft),
                            _buildChapterBeatRow(chapters[i].cast<String, dynamic>()),
                          ],
                        ],
                      ),
                    ],
                    if (pending.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _sectionCard(
                        title: '7. 刻意留白 [待定] 项（不强行锁死）',
                        children: [
                          for (final p in pending)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '• $p',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: CangjieColors.t2,
                                  height: 1.45,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if ((controller.toastMessage ?? '').isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: card.committed ? CangjieColors.accBg : CangjieColors.fill,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: card.committed
                          ? CangjieColors.acc.withValues(alpha: 0.35)
                          : CangjieColors.line,
                    ),
                  ),
                  child: Text(
                    controller.toastMessage!,
                    style: TextStyle(
                      fontSize: 12,
                      color: card.committed ? CangjieColors.accText : CangjieColors.t1,
                    ),
                  ),
                ),
              _buildBottomBar(context, isCommitting),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSummaryBanner(PlanCardAttachment card, Map<String, dynamic>? critic) {
    final criticStatus = (critic?['status'] ?? 'PASS').toString();
    final criticSummary = (critic?['summary'] ?? '').toString();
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
              criticStatus.toUpperCase() == 'PASS'
                  ? StateChipBadge.done('红队审计 $criticStatus')
                  : StateChipBadge.warn('红队审计 $criticStatus'),
              const SizedBox(width: 8),
              if (card.committed) StateChipBadge.done('已批准入库'),
              const Spacer(),
              Text(
                '#${card.planHash.length > 6 ? card.planHash.substring(0, 6) : card.planHash}',
                style: const TextStyle(fontSize: 11, color: CangjieColors.t3),
              ),
            ],
          ),
          if (card.summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              card.summary,
              style: const TextStyle(
                fontSize: 13,
                height: 1.45,
                color: CangjieColors.t1,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if (criticSummary.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '审计结论：$criticSummary',
              style: const TextStyle(
                fontSize: 12,
                height: 1.4,
                color: CangjieColors.accText,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required List<Widget> children,
    bool highlightAccent = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlightAccent
              ? CangjieColors.acc.withValues(alpha: 0.35)
              : CangjieColors.line,
        ),
        boxShadow: CangjieShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: CangjieColors.t1,
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: CangjieColors.t3),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.8,
                height: 1.48,
                color: CangjieColors.t1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCharacterRow(Map<String, dynamic> c) {
    final name = (c['name'] ?? '角色').toString();
    final role = (c['role'] ?? '').toString();
    final desc = PlotPilotClient.resolveCharacterDescription(c);
    final hidden = (c['hidden_profile'] ?? c['hidden'] ?? '').toString();
    final motiv = (c['core_motivation'] ?? c['motivation'] ?? '').toString();
    final lack = (c['inner_lack'] ?? '').toString();
    final tic = (c['verbal_tic'] ?? c['voice'] ?? '').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              name,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: CangjieColors.t1,
              ),
            ),
            if (role.isNotEmpty) ...[
              const SizedBox(width: 8),
              StateChipBadge(text: role),
            ],
          ],
        ),
        if (desc.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            desc,
            style: const TextStyle(fontSize: 12.6, height: 1.45, color: CangjieColors.t2),
          ),
        ],
        if (motiv.isNotEmpty || lack.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '动机/缺口：${motiv.isEmpty ? '-' : motiv}${lack.isEmpty ? '' : '（怕失去：$lack）'}',
            style: const TextStyle(fontSize: 12, color: CangjieColors.t1),
          ),
        ],
        if (hidden.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            '里层暗线（第 ${c['reveal_chapter'] ?? '?'} 章揭）：$hidden',
            style: const TextStyle(fontSize: 12, color: CangjieColors.accText),
          ),
        ],
        if (tic.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            '对话口癖：$tic',
            style: const TextStyle(fontSize: 11.8, color: CangjieColors.t3),
          ),
        ],
      ],
    );
  }

  Widget _buildChapterBeatRow(Map<String, dynamic> ch) {
    final numVal = (ch['chapter_number'] as num?)?.toInt() ?? 1;
    final title = (ch['title'] ?? '').toString();
    final hint = (ch['generation_hint'] ?? '').toString();
    final beats = ((ch['micro_beats'] as List?) ?? const [])
        .map(PlotPilotClient.normalizeMicroBeatMap)
        .whereType<Map<String, dynamic>>()
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '第 $numVal 章${title.isNotEmpty ? '：$title' : ''}',
          style: const TextStyle(
            fontSize: 13.2,
            fontWeight: FontWeight.w700,
            color: CangjieColors.t1,
          ),
        ),
        if (hint.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            '强约束：$hint',
            style: const TextStyle(fontSize: 12, height: 1.45, color: CangjieColors.accText),
          ),
        ],
        for (var i = 0; i < beats.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              '${i + 1}. [${beats[i]['focus'] ?? 'pacing'}] ${beats[i]['description'] ?? ''}',
              style: const TextStyle(fontSize: 12.4, height: 1.45, color: CangjieColors.t1),
            ),
          ),
      ],
    );
  }

  Widget _buildBottomBar(BuildContext context, bool isCommitting) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, 12 + bottomPad),
      decoration: const BoxDecoration(
        color: CangjieColors.surface,
        border: Border(top: BorderSide(color: CangjieColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SpringTap(
              onTap: () => Navigator.of(context).pop(),
              pressedScale: 0.97,
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: CangjieColors.fill,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '返回对话微调',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: CangjieColors.t1,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SpringTap(
              onTap: (card.committed || isCommitting)
                  ? null
                  : () async {
                      await controller.commitPlanCard(card);
                    },
              pressedScale: 0.97,
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: card.committed ? CangjieColors.accBg : const Color(0xFFD0522A),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: isCommitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        card.committed ? '已写入 PlotPilot 正史 ✓' : '批准并一键入库 PlotPilot',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: card.committed ? CangjieColors.accText : Colors.white,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _dimLabel(String key) {
    switch (key) {
      case 'core_rules':
        return '核心法则（力量/物理/规则）';
      case 'geography':
        return '地理生态与资源分布';
      case 'society':
        return '势力结构与阶层经济';
      case 'culture':
        return '历史脉络、信仰与禁忌';
      case 'daily_life':
        return '衣食住行沉浸感细节';
      default:
        return key;
    }
  }
}
