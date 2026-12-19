import 'dart:async';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import '../models/cangjie_models.dart';
import '../services/cangjie_controller.dart';
import '../theme/cangjie_tokens.dart';
import 'cangjie_icons.dart';
import 'fold_box.dart';

/// Floating bottom composer dock, attachment popover, ask-card, and toast.
class ComposerDock extends StatefulWidget {
  final CangjieController controller;

  const ComposerDock({super.key, required this.controller});

  @override
  State<ComposerDock> createState() => _ComposerDockState();
}

class _ComposerDockState extends State<ComposerDock> {
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final GlobalKey _dockKey = GlobalKey();
  final GlobalKey _askCardKey = GlobalKey();
  bool _focused = false;

  bool get _overlayBlocksComposerFocus {
    final c = widget.controller;
    return c.sheetOpen ||
        c.leftDrawerOpen ||
        c.rightDrawerOpen ||
        c.novelModalOpen ||
        (c.askCardVisible && !c.askCardCollapsed);
  }

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (_focused != _focusNode.hasFocus) {
        setState(() => _focused = _focusNode.hasFocus);
      }
    });
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    final blocked = _overlayBlocksComposerFocus;
    if (_focusNode.canRequestFocus == blocked) {
      _focusNode.canRequestFocus = !blocked;
      if (blocked && _focusNode.hasFocus) {
        _focusNode.unfocus();
      }
    }
    final ctrlText = widget.controller.draftText;
    if (ctrlText != _textCtrl.text) {
      _textCtrl.value = TextEditingValue(
        text: ctrlText,
        selection: TextSelection.collapsed(offset: ctrlText.length),
      );
      if (mounted) setState(() {});
    }
    _scheduleDockHeightSync();
  }

  void _scheduleDockHeightSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = widget.controller;
      double h = 0;
      if (c.askCardVisible) {
        final askBox =
            _askCardKey.currentContext?.findRenderObject() as RenderBox?;
        if (askBox != null && askBox.hasSize) {
          h = askBox.size.height;
        }
      }
      if (h <= 0) {
        final dockBox =
            _dockKey.currentContext?.findRenderObject() as RenderBox?;
        if (dockBox != null && dockBox.hasSize) {
          h = dockBox.size.height;
        }
      }
      if (h > 0) {
        c.updateComposerDockHeight(h);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _textCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    final text = _textCtrl.text;
    widget.controller.updateDraft(text);
    await widget.controller.sendMessage();
  }

  Future<void> _pickImage(ImageSource source) async {
    widget.controller.closeAttachMenu();
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: source);
      if (file == null) return;
      widget.controller.addReference(
        RefAttachment(
          id: 'img_${DateTime.now().millisecondsSinceEpoch}',
          label: file.name,
          kind: 'image',
          payload: file.path,
        ),
        closeRight: false,
      );
    } catch (_) {
      widget.controller.showToast(
        source == ImageSource.camera ? '未授予相机权限或无可用相机' : '未选择图片',
      );
    }
  }

  Future<void> _pickFile() async {
    widget.controller.closeAttachMenu();
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md', 'json', 'yaml', 'yml', 'docx', 'pdf'],
      );
      if (file == null) return;
      widget.controller.addReference(
        RefAttachment(
          id: 'file_${DateTime.now().millisecondsSinceEpoch}',
          label: file.name,
          kind: 'file',
          payload: file.path,
        ),
        closeRight: false,
      );
    } catch (_) {
      widget.controller.showToast('打开文件选择器失败');
    }
  }

  void _openBibleReferencePicker() {
    final c = widget.controller;
    c.closeAttachMenu();
    showModalBottomSheet(
      context: context,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '引用设定集',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: CangjieColors.t1,
                  ),
                ),
                const SizedBox(height: 10),
                ...c.characters.map(
                  (ch) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: ch.c1,
                      child: Text(
                        ch.name.runes.isNotEmpty
                            ? String.fromCharCode(ch.name.runes.first)
                            : '角',
                        style: const TextStyle(color: Colors.white, fontSize: 11),
                      ),
                    ),
                    title: Text('${ch.name} · 人物卡'),
                    subtitle: Text(ch.roleSummary),
                    onTap: () {
                      Navigator.pop(context);
                      c.addReference(
                        RefAttachment(
                          id: 'char_${ch.id}',
                          label: '${ch.name} · 人物卡',
                          kind: 'character',
                          payload: ch.voiceStyle,
                        ),
                        closeRight: false,
                      );
                    },
                  ),
                ),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    radius: 14,
                    backgroundColor: CangjieColors.darkBtn,
                    child: Icon(Icons.auto_stories, size: 14, color: Colors.white),
                  ),
                  title: Text('伏笔账 · ${c.foreshadows.length} 条'),
                  subtitle: const Text('引用当前未回收与已埋伏笔清单'),
                  onTap: () {
                    Navigator.pop(context);
                    c.addReference(
                      RefAttachment(
                        id: 'fs_all',
                        label: '伏笔账 · ${c.foreshadows.length} 条',
                        kind: 'foreshadow',
                      ),
                      closeRight: false,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final bottomPad = MediaQuery.viewInsetsOf(context).bottom > 0
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;
    final hasInput = _textCtrl.text.trim().isNotEmpty || c.pendingRefs.isNotEmpty;
    final blocked = _overlayBlocksComposerFocus;
    if (_focusNode.canRequestFocus == blocked) {
      _focusNode.canRequestFocus = !blocked;
    }
    _scheduleDockHeightSync();

    return Stack(
      children: [
        // Dismiss attach menu when tapping outside
        if (c.attachMenuOpen)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: c.closeAttachMenu,
            ),
          ),

        // Bottom dock gradient + composer capsule
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            key: _dockKey,
            padding: EdgeInsets.fromLTRB(14, 28, 14, 14 + bottomPad),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.0, 0.34, 0.65, 1.0],
                colors: [
                  Color.fromRGBO(244, 244, 246, 0.0),
                  Color.fromRGBO(244, 244, 246, 0.90),
                  CangjieColors.bg,
                  CangjieColors.bg,
                ],
              ),
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: CangjieCurves.ease,
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
              decoration: BoxDecoration(
                color: CangjieColors.surface,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: const Color.fromRGBO(0, 0, 0, 0.04),
                ),
                boxShadow: _focused
                    ? CangjieShadows.composerFocused
                    : CangjieShadows.composer,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (c.pendingRefs.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 1, 4, 7),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: c.pendingRefs
                            .map(
                              (ref) => Container(
                                height: 26,
                                padding: const EdgeInsets.only(left: 9, right: 5),
                                decoration: BoxDecoration(
                                  color: const Color.fromRGBO(0, 0, 0, 0.05),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.description_outlined,
                                      size: 12,
                                      color: Color(0xFF6A6A75),
                                    ),
                                    const SizedBox(width: 5),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 160),
                                      child: Text(
                                        ref.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF3A3A44),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    GestureDetector(
                                      onTap: () => c.removeReference(ref.id),
                                      child: const Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: Color(0xFF8A8A95),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 122),
                    child: TextField(
                      controller: _textCtrl,
                      focusNode: _focusNode,
                      maxLines: null,
                      minLines: 1,
                      onChanged: (v) {
                        c.updateDraft(v);
                        setState(() {});
                      },
                      style: const TextStyle(
                        fontSize: 15.5,
                        height: 1.5,
                        color: Color(0xFF101014),
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.fromLTRB(7, 4, 7, 8),
                        border: InputBorder.none,
                        hintText: '发消息...',
                        hintStyle: TextStyle(color: Color(0xFFABABB6)),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      SpringTap(
                        onTap: c.toggleVoiceListening,
                        pressedScale: 0.88,
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: c.isVoiceListening
                                ? CangjieColors.accBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          alignment: Alignment.center,
                          child: CangjieIcon(
                            'voice_wave',
                            size: 19,
                            color: c.isVoiceListening
                                ? CangjieColors.acc
                                : const Color(0xFF33333D),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SpringTap(
                            onTap: () {
                              _focusNode.unfocus();
                              c.openSheet('models');
                            },
                            pressedScale: 0.96,
                            child: Container(
                              height: 38,
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              constraints: const BoxConstraints(maxWidth: 230),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CangjieIcon(
                                    c.activeChatModelIconKey,
                                    size: 18,
                                    color: c.routing.chatModel.trim().isEmpty
                                        ? const Color(0xFF8E8E99)
                                        : const Color(0xFF1B1B22),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      c.routing.chatModel.trim().isEmpty
                                          ? '未配置模型'
                                          : c.routing.chatModel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: c.routing.chatModel.trim().isEmpty
                                            ? CangjieColors.t3
                                            : CangjieColors.t1,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 15,
                                    color: Color(0xFFA3A3AE),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Semantics(
                        button: true,
                        label: '添加附件',
                        child: SpringTap(
                          onTap: c.toggleAttachMenu,
                          pressedScale: 0.88,
                          child: const SizedBox(
                            width: 38,
                            height: 38,
                            child: Icon(
                              Icons.add_rounded,
                              size: 22,
                              color: Color(0xFF33333D),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Semantics(
                        button: true,
                        label: c.isSending ? '停止生成' : '发送消息',
                        child: SpringTap(
                          onTap: c.isSending
                              ? c.cancelActiveTurn
                              : (hasInput ? _handleSend : null),
                          pressedScale: 0.88,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            curve: CangjieCurves.ease,
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: (hasInput || c.isSending)
                                  ? CangjieColors.darkBtn
                                  : const Color.fromRGBO(0, 0, 0, 0.09),
                              shape: BoxShape.circle,
                              boxShadow: (hasInput || c.isSending)
                                  ? const [
                                      BoxShadow(
                                        color: Color.fromRGBO(0, 0, 0, 0.18),
                                        blurRadius: 12,
                                        offset: Offset(0, 4),
                                      ),
                                    ]
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: c.isSending
                                ? const Icon(
                                    Icons.stop_rounded,
                                    size: 20,
                                    color: Colors.white,
                                  )
                                : const CangjieIcon(
                                    'send_up',
                                    size: 20,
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
          ),
        ),

        // Floating attachment popover above `+`
        Positioned(
          right: 16,
          bottom: 84 + bottomPad,
          child: IgnorePointer(
            ignoring: !c.attachMenuOpen,
            child: AnimatedOpacity(
              opacity: c.attachMenuOpen ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: CangjieCurves.ease,
              child: AnimatedScale(
                scale: c.attachMenuOpen ? 1.0 : 0.94,
                alignment: Alignment.bottomRight,
                duration: const Duration(milliseconds: 300),
                curve: CangjieCurves.spring,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: Container(
                      width: 194,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color.fromRGBO(0, 0, 0, 0.06),
                        ),
                        boxShadow: CangjieShadows.floating,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _AttachItem(
                            icon: Icons.photo_camera_outlined,
                            label: '拍照',
                            onTap: () => _pickImage(ImageSource.camera),
                          ),
                          _AttachItem(
                            icon: Icons.photo_library_outlined,
                            label: '从相册选择',
                            onTap: () => _pickImage(ImageSource.gallery),
                          ),
                          _AttachItem(
                            icon: Icons.upload_file_outlined,
                            label: '上传文件',
                            onTap: _pickFile,
                          ),
                          _AttachItem(
                            icon: Icons.menu_book_outlined,
                            label: '引用设定集',
                            onTap: _openBibleReferencePicker,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // Floating Ask Card (A/B/C/D structured questions, collapsible)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _AskCardOverlay(key: _askCardKey, controller: c),
        ),
      ],
    );
  }
}

class _AttachItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _AttachItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      onTap: onTap,
      pressedScale: 0.96,
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Icon(icon, size: 17, color: const Color(0xFF4B4B56)),
            const SizedBox(width: 10),
            Text(
              label,
              style: const TextStyle(fontSize: 13.5, color: Color(0xFF17171C)),
            ),
          ],
        ),
      ),
    );
  }
}

class _AskCardOverlay extends StatefulWidget {
  final CangjieController controller;

  const _AskCardOverlay({super.key, required this.controller});

  @override
  State<_AskCardOverlay> createState() => _AskCardOverlayState();
}

class _AskCardOverlayState extends State<_AskCardOverlay> {
  final TextEditingController _otherCtrl = TextEditingController();
  Timer? _autoNextTimer;

  @override
  void dispose() {
    _autoNextTimer?.cancel();
    _otherCtrl.dispose();
    super.dispose();
  }

  void _syncOtherInput(AskQuestionItem q) {
    if (_otherCtrl.text != q.otherText) {
      _otherCtrl.text = q.otherText;
      _otherCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _otherCtrl.text.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final show = c.askCardVisible &&
        c.askQuestions.isNotEmpty &&
        (c.activeAskConvId == null || c.activeAskConvId == c.activeConvId);
    final bottomPad = MediaQuery.viewInsetsOf(context).bottom > 0
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;

    if (!show) {
      return const SizedBox.shrink();
    }

    final idx = c.askIndex.clamp(0, c.askQuestions.length - 1);
    final q = c.askQuestions[idx];
    final isLast = idx == c.askQuestions.length - 1;
    final collapsed = c.askCardCollapsed;
    final answeredCount = c.askQuestions.where((e) => e.selectedKey != null).length;
    _syncOtherInput(q);

    return AnimatedSlide(
      offset: show ? Offset.zero : const Offset(0, 0.25),
      duration: const Duration(milliseconds: 420),
      curve: CangjieCurves.ease,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          14,
          collapsed ? 10 : 14,
          14,
          (collapsed ? 12 : 16) + bottomPad,
        ),
        decoration: const BoxDecoration(
          color: CangjieColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          boxShadow: [
            BoxShadow(
              color: Color.fromRGBO(20, 22, 30, 0.16),
              blurRadius: 44,
              offset: Offset(0, -14),
            ),
            BoxShadow(
              color: Color.fromRGBO(20, 22, 30, 0.05),
              blurRadius: 8,
              offset: Offset(0, -2),
            ),
          ],
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 360),
          curve: CangjieCurves.ease,
          alignment: Alignment.bottomCenter,
          child: collapsed
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: c.toggleAskCardCollapsed,
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: CangjieColors.accBg,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.help_outline_rounded,
                          size: 16,
                          color: CangjieColors.accText,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '提问待确认 · ${idx + 1}/${c.askQuestions.length}'
                              '${answeredCount > 0 ? "（已选 $answeredCount）" : ""}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CangjieColors.t1,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              q.prompt,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: CangjieColors.t2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: CangjieColors.darkBtn,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '展开作答',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(width: 3),
                            Icon(
                              Icons.keyboard_arrow_up_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        RichText(
                          text: TextSpan(
                            text: '问题 ',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF8A8A95),
                            ),
                            children: [
                              TextSpan(
                                text: '${idx + 1}/${c.askQuestions.length}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF14141A),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed:
                              idx > 0 ? () => c.goAskQuestion(-1) : null,
                          icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          visualDensity: VisualDensity.compact,
                        ),
                        Text(
                          '${idx + 1}',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF14141A),
                          ),
                        ),
                        IconButton(
                          onPressed:
                              !isLast ? () => c.goAskQuestion(1) : null,
                          icon: const Icon(Icons.chevron_right_rounded, size: 20),
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 4),
                        SpringTap(
                          onTap: c.toggleAskCardCollapsed,
                          pressedScale: 0.94,
                          child: Container(
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            decoration: BoxDecoration(
                              color: CangjieColors.fill,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: Color(0xFF56565F),
                                ),
                                SizedBox(width: 2),
                                Text(
                                  '折叠',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF56565F),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 10),
                      child: Text(
                        q.prompt,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: CangjieColors.t1,
                          height: 1.4,
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * 0.34,
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...q.options.map((opt) {
                              final sel = q.selectedKey == opt.key;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: SpringTap(
                                  onTap: () {
                                    _autoNextTimer?.cancel();
                                    c.selectAskOption(idx, opt.key);
                                    if (!isLast) {
                                      _autoNextTimer = Timer(
                                        const Duration(milliseconds: 320),
                                        () {
                                          if (c.askIndex == idx &&
                                              c.askCardVisible &&
                                              !c.askCardCollapsed) {
                                            c.goAskQuestion(1);
                                          }
                                        },
                                      );
                                    }
                                  },
                                  pressedScale: 0.985,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    decoration: BoxDecoration(
                                      color: sel
                                          ? const Color.fromRGBO(20, 22, 30, 0.06)
                                          : const Color.fromRGBO(
                                              20, 22, 30, 0.035),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: sel
                                            ? const Color.fromRGBO(
                                                20, 22, 30, 0.16)
                                            : Colors.transparent,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 200),
                                          width: 26,
                                          height: 26,
                                          decoration: BoxDecoration(
                                            color: sel
                                                ? const Color(0xFF101014)
                                                : Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: sel
                                                ? null
                                                : Border.all(
                                                    color: const Color.fromRGBO(
                                                        0, 0, 0, 0.07),
                                                  ),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            opt.key,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: sel
                                                  ? Colors.white
                                                  : const Color(0xFF6D6D78),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Text(
                                            opt.value,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              height: 1.45,
                                              color: Color(0xFF2C2C34),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                            Container(
                              height: 52,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: q.selectedKey == 'OTHER'
                                    ? Colors.white
                                    : const Color.fromRGBO(20, 22, 30, 0.035),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: q.selectedKey == 'OTHER'
                                      ? const Color.fromRGBO(20, 22, 30, 0.18)
                                      : Colors.transparent,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: q.selectedKey == 'OTHER'
                                          ? const Color(0xFF101014)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: const Color.fromRGBO(
                                            0, 0, 0, 0.07),
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      const ['A', 'B', 'C', 'D', 'E', 'F', 'G']
                                          [q.options.length.clamp(0, 6)],
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: q.selectedKey == 'OTHER'
                                            ? Colors.white
                                            : const Color(0xFF6D6D78),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: _otherCtrl,
                                      onChanged: (v) {
                                        _autoNextTimer?.cancel();
                                        c.updateAskOtherText(idx, v);
                                      },
                                      style: const TextStyle(
                                        fontSize: 14,
                                        color: Color(0xFF101014),
                                      ),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        border: InputBorder.none,
                                        hintText: '其他',
                                        hintStyle:
                                            TextStyle(color: Color(0xFFB0B0BB)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => c.submitAskAnswers(skipAll: true),
                          child: const Text(
                            '全部跳过',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Color(0xFF6A6A75),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!isLast) ...[
                              TextButton(
                                onPressed: () => c.goAskQuestion(1),
                                child: const Text(
                                  '跳过',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: Color(0xFF2F2F38),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            SpringTap(
                              onTap: isLast
                                  ? () => c.submitAskAnswers()
                                  : () => c.goAskQuestion(1),
                              pressedScale: 0.96,
                              child: Container(
                                height: 46,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 22),
                                decoration: BoxDecoration(
                                  color: CangjieColors.darkBtn,
                                  borderRadius: BorderRadius.circular(13),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color.fromRGBO(16, 16, 20, 0.18),
                                      blurRadius: 16,
                                      offset: Offset(0, 6),
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  isLast ? '提交' : '下一题',
                                  style: const TextStyle(
                                    fontSize: 14,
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
                  ],
                ),
        ),
      ),
    );
  }
}
