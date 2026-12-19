import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import '../services/cangjie_controller.dart';
import '../theme/cangjie_tokens.dart';
import 'cangjie_icons.dart';
import 'fold_box.dart';

/// Left drawer (78% width) mirroring `仓颉UI原型.html`'s novel/conversation tree.
class LeftDrawerPanel extends StatelessWidget {
  final CangjieController controller;

  const LeftDrawerPanel({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final c = controller;

    return Container(
      decoration: const BoxDecoration(
        color: CangjieColors.drawerLeftBg,
        borderRadius: BorderRadius.horizontal(right: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(20, 22, 30, 0.16),
            blurRadius: 60,
            offset: Offset(26, 0),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Brand header
          Padding(
            padding: EdgeInsets.fromLTRB(18, topPad + 14, 18, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF2B2B33), Color(0xFF0D0D11)],
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color.fromRGBO(16, 16, 20, 0.24),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '仓',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '仓颉',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: CangjieColors.t1,
                      ),
                    ),
                    SizedBox(height: 1),
                    Text(
                      '小说 Agent',
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 0.4,
                        color: Color(0xFFA5A5B0),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Create Novel CTA
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: SpringTap(
              onTap: c.openNovelModal,
              pressedScale: 0.975,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: CangjieColors.lineSoft),
                  boxShadow: CangjieShadows.pill,
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CangjieIcon('book_plus', size: 19, color: Color(0xFF14141A)),
                    SizedBox(width: 8),
                    Text(
                      '创建小说',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                        color: Color(0xFF14141A),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Group label + project list
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 2, bottom: 20),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                  child: Row(
                    children: [
                      const Text(
                        '小说',
                        style: TextStyle(fontSize: 12, color: CangjieColors.t3),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${c.novels.length}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFFA5A5B0),
                        ),
                      ),
                      const Spacer(),
                      SpringTap(
                        onTap: () => c.createNewConversation(),
                        pressedScale: 0.955,
                        child: Container(
                          height: 29,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: CangjieColors.surface,
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(
                              color: const Color.fromRGBO(0, 0, 0, 0.055),
                            ),
                            boxShadow: CangjieShadows.pill,
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_rounded,
                                  size: 14, color: Color(0xFF2A2A32)),
                              SizedBox(width: 4),
                              Text(
                                '新建对话',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF1C1C23),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final proj in c.novels) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => c.toggleNovelExpanded(proj.id),
                    onLongPress: () => _confirmDeleteNovel(context, c, proj.id, proj.title),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [proj.gradientStart, proj.gradientEnd],
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              proj.markChar,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              proj.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1A1A20),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: CangjieColors.fill,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '${proj.conversations.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFA5A5B0),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: proj.expanded ? 0.0 : -0.25,
                            duration: const Duration(milliseconds: 360),
                            curve: CangjieCurves.ease,
                            child: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: CangjieColors.t3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SmoothFold(
                    open: proj.expanded,
                    child: Column(
                      children: proj.conversations.map((conv) {
                        final active = conv.id == c.activeConvId;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => c.selectConversation(conv.id),
                          onLongPress: () => _confirmDeleteConversation(
                            context,
                            c,
                            proj.id,
                            conv.id,
                            conv.title,
                          ),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.fromLTRB(58, 12, 14, 12),
                            decoration: BoxDecoration(
                              color: active
                                  ? CangjieColors.surface
                                  : Colors.transparent,
                              border: active
                                  ? const Border(
                                      top: BorderSide(
                                          color: Color.fromRGBO(20, 22, 30, 0.05)),
                                      bottom: BorderSide(
                                          color:
                                              Color.fromRGBO(20, 22, 30, 0.045)),
                                    )
                                  : null,
                            ),
                            child: Text(
                              conv.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                height: 1.4,
                                fontWeight:
                                    active ? FontWeight.w600 : FontWeight.w400,
                                color: active
                                    ? CangjieColors.t1
                                    : const Color(0xFF2A2A32),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Settings footer
          Container(
            padding: EdgeInsets.fromLTRB(10, 8, 10, 10 + bottomPad),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: CangjieColors.lineSoft),
              ),
            ),
            child: SpringTap(
              onTap: () => c.openSheet('settings'),
              pressedScale: 0.985,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: CangjieColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: CangjieColors.line),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.settings_outlined,
                        size: 17,
                        color: Color(0xFF3F3F49),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '设置',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: CangjieColors.t1,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            c.liveGateway == null
                                ? 'API 密钥 · 模型目录'
                                : c.runtimeStatusSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF8C8C97),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: Color(0xFFC2C2CC),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteNovel(
    BuildContext context,
    CangjieController c,
    String novelId,
    String title,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除小说'),
        content: Text('确定删除《$title》及其所有本地对话记录吗？\n若已同步至 PlotPilot，将同时尝试删除对应正史库。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              c.deleteNovel(novelId);
            },
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFD9534F)),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteConversation(
    BuildContext context,
    CangjieController c,
    String novelId,
    String convId,
    String title,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除对话'),
        content: Text('确定删除对话「$title」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              c.deleteConversation(novelId, convId);
            },
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFD9534F)),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}

/// Centered blurred modal for creating a new novel.
class CreateNovelModal extends StatefulWidget {
  final CangjieController controller;

  const CreateNovelModal({super.key, required this.controller});

  @override
  State<CreateNovelModal> createState() => _CreateNovelModalState();
}

class _CreateNovelModalState extends State<CreateNovelModal> {
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _confirm() {
    final text = _nameCtrl.text.trim();
    if (text.isEmpty) return;
    widget.controller.createNovel(text);
    _nameCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.controller.novelModalOpen;
    if (!open) return const SizedBox.shrink();

    final filled = _nameCtrl.text.trim().isNotEmpty;
    return Stack(
      alignment: Alignment.center,
      children: [
          GestureDetector(
            onTap: widget.controller.closeNovelModal,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: Container(
                color: const Color.fromRGBO(12, 12, 16, 0.38),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              24,
              16,
              24,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.93, end: 1.0),
              duration: const Duration(milliseconds: 340),
              curve: CangjieCurves.ease,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 330),
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: const [
                    BoxShadow(
                      color: Color.fromRGBO(15, 17, 24, 0.38),
                      blurRadius: 70,
                      offset: Offset(0, 30),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '新建小说',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '先给它一个名字，之后随时可以改。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.6,
                        color: Color(0xFF8E8E99),
                      ),
                    ),
                    const SizedBox(height: 15),
                    Container(
                      height: 48,
                      padding: const EdgeInsets.only(left: 14, right: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F6F8),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: const Color.fromRGBO(0, 0, 0, 0.07),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _nameCtrl,
                              autofocus: true,
                              maxLength: 24,
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) => _confirm(),
                              decoration: const InputDecoration(
                                counterText: '',
                                border: InputBorder.none,
                                hintText: '例如：太初洪荒录 / 沧海志异',
                                hintStyle: TextStyle(color: Color(0xFFB4B4BE)),
                              ),
                            ),
                          ),
                          if (_nameCtrl.text.isNotEmpty)
                            IconButton(
                              onPressed: () {
                                _nameCtrl.clear();
                                setState(() {});
                              },
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: Color(0xFF9A9AA5),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: SpringTap(
                            onTap: widget.controller.closeNovelModal,
                            pressedScale: 0.97,
                            child: Container(
                              height: 46,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2F2F4),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                '取消',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF2A2A32),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: SpringTap(
                            onTap: filled ? _confirm : null,
                            pressedScale: 0.97,
                            child: Container(
                              height: 46,
                              decoration: BoxDecoration(
                                color: filled
                                    ? CangjieColors.darkBtn
                                    : const Color(0xFFE9E9EE),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '确认',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: filled
                                      ? Colors.white
                                      : const Color(0xFFA8A8B3),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
        ],
    );
  }
}
