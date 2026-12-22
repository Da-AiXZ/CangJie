import 'dart:math';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../models/cangjie_models.dart';
import '../screens/standalone/plan_blueprint_page.dart';
import '../services/cangjie_controller.dart';
import '../theme/cangjie_tokens.dart';
import 'cangjie_icons.dart';
import 'fold_box.dart';

/// Main chat pane: frosted sticky topbar, empty state, and message thread.
class ChatArea extends StatefulWidget {
  final CangjieController controller;

  const ChatArea({super.key, required this.controller});

  @override
  State<ChatArea> createState() => _ChatAreaState();
}

class _ChatAreaState extends State<ChatArea> {
  bool _scrolled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (widget.controller.activeConversation.messages.isEmpty && _scrolled) {
      setState(() => _scrolled = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final conv = c.activeConversation;
    final mq = MediaQuery.of(context);
    final topPad = mq.padding.top;
    final reservedBottom =
        max(146.0, c.composerDockHeight + mq.viewInsets.bottom + 18.0);

    return Stack(
      children: [
        // Scrollable chat content
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 340),
            switchInCurve: CangjieCurves.ease,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, anim) {
              final dir = c.convSwapDir.toDouble();
              final slide = Tween<Offset>(
                begin: Offset(0.06 * dir, 0),
                end: Offset.zero,
              ).animate(anim);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: conv.messages.isEmpty
                ? _EmptyStateView(
                    key: ValueKey('empty_${conv.id}'),
                    topInset: topPad + 58,
                    onSelectChip: (seed) => c.sendMessage(seed),
                  )
                : _ConversationThreadView(
                    key: ValueKey('thread_${conv.id}'),
                    controller: c,
                    conversation: conv,
                    topPad: topPad,
                    reservedBottom: reservedBottom,
                    onScrolledChanged: (v) {
                      if (_scrolled != v && mounted) {
                        setState(() => _scrolled = v);
                      }
                    },
                  ),
          ),
        ),

        // Top gradient veil fading smoothly from 0% transparency (opaque) at top
        // across the title row to 100% transparency at the bottom edge.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: topPad + 86,
          child: IgnorePointer(
            child: Container(
              key: const Key('chat_topbar_gradient'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.42, 0.64, 0.84, 1.0],
                  colors: [
                    CangjieColors.bg,
                    CangjieColors.bg,
                    CangjieColors.bg.withValues(alpha: 0.94),
                    CangjieColors.bg.withValues(alpha: 0.54),
                    CangjieColors.bg.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Topbar controls
        Positioned(
          top: topPad,
          left: 0,
          right: 0,
          height: 58,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: '打开书库与会话',
                  child: SpringTap(
                    onTap: c.openLeftDrawer,
                    pressedScale: 0.90,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: CangjieColors.surface,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color.fromRGBO(0, 0, 0, 0.03),
                        ),
                        boxShadow: CangjieShadows.pill,
                      ),
                      alignment: Alignment.center,
                      child: const CangjieIcon('menu_left', size: 22),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    conv.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.1,
                      color: CangjieColors.t1,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  height: 44,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: const Color.fromRGBO(0, 0, 0, 0.035),
                    ),
                    boxShadow: CangjieShadows.pill,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        button: true,
                        label: '新建对话',
                        child: SpringTap(
                          onTap: () => c.createNewConversation(),
                          pressedScale: 0.93,
                          child: Container(
                            width: 44,
                            height: 38,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(19),
                            ),
                            alignment: Alignment.center,
                            child: const CangjieIcon('new_chat', size: 23),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Semantics(
                        button: true,
                        label: '打开写作引擎台',
                        child: SpringTap(
                          onTap: c.openRightDrawer,
                          pressedScale: 0.93,
                          child: Container(
                            width: 44,
                            height: 38,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(19),
                            ),
                            alignment: Alignment.center,
                            child: const CangjieIcon('dots_h', size: 19),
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
      ],
    );
  }
}

class _ConversationThreadView extends StatefulWidget {
  final CangjieController controller;
  final ConversationThread conversation;
  final double topPad;
  final double reservedBottom;
  final ValueChanged<bool> onScrolledChanged;

  const _ConversationThreadView({
    super.key,
    required this.controller,
    required this.conversation,
    required this.topPad,
    required this.reservedBottom,
    required this.onScrolledChanged,
  });

  @override
  State<_ConversationThreadView> createState() =>
      _ConversationThreadViewState();
}

class _ConversationThreadViewState extends State<_ConversationThreadView> {
  final ScrollController _scrollController = ScrollController();
  bool _autoFollow = true;
  bool _showScrollToBottom = false;
  bool _pointerDown = false;
  int _lastMsgCount = 0;
  int _lastRevision = -1;
  double _lastReservedBottom = -1;

  @override
  void initState() {
    super.initState();
    _lastMsgCount = widget.conversation.messages.length;
    _lastRevision = widget.controller.contentRevision;
    _lastReservedBottom = widget.reservedBottom;
    _scrollController.addListener(_onScroll);
    widget.controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottomSettled(6));
  }

  @override
  void didUpdateWidget(covariant _ConversationThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.reservedBottom - _lastReservedBottom).abs() > 2.0) {
      _lastReservedBottom = widget.reservedBottom;
      if (_autoFollow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_autoFollow || !_scrollController.hasClients) return;
          final max = _scrollController.position.maxScrollExtent;
          if ((max - _scrollController.offset).abs() > 0.5) {
            _scrollController.jumpTo(max);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    widget.onScrolledChanged(pos.pixels > 6);
    final dist = (pos.maxScrollExtent - pos.pixels).clamp(0.0, double.infinity);
    final nextShow = dist > 56.0 || (!_autoFollow && dist > 18.0);
    if (nextShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = nextShow);
    }
  }

  void _jumpToBottomSettled([int passesLeft = 5]) {
    if (!mounted) return;
    if (!_scrollController.hasClients) {
      if (passesLeft > 0) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _jumpToBottomSettled(passesLeft - 1));
      }
      return;
    }
    final pos = _scrollController.position;
    final max = pos.maxScrollExtent;
    if ((max - pos.pixels).abs() > 0.5) {
      _scrollController.jumpTo(max);
    }
    if (passesLeft > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_autoFollow || !_scrollController.hasClients) return;
        final newMax = _scrollController.position.maxScrollExtent;
        if ((newMax - _scrollController.offset).abs() > 1.0) {
          _jumpToBottomSettled(passesLeft - 1);
        } else if (_showScrollToBottom) {
          setState(() => _showScrollToBottom = false);
        }
      });
    } else if (_showScrollToBottom && _autoFollow) {
      setState(() => _showScrollToBottom = false);
    }
  }

  void _onControllerChanged() {
    final c = widget.controller;
    if (c.activeConvId != widget.conversation.id) return;
    final count = widget.conversation.messages.length;
    if (count > _lastMsgCount && c.isSending) {
      _autoFollow = true;
    }
    if (count != _lastMsgCount || _lastRevision != c.contentRevision) {
      _lastMsgCount = count;
      _lastRevision = c.contentRevision;
      if (_autoFollow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_autoFollow || !_scrollController.hasClients) return;
          final max = _scrollController.position.maxScrollExtent;
          if ((max - _scrollController.offset).abs() > 0.5) {
            _scrollController.jumpTo(max);
          }
        });
      }
    }
  }

  void _interruptFollowFromUser() {
    if (_autoFollow) {
      setState(() {
        _autoFollow = false;
        if (_scrollController.hasClients) {
          final dist =
              _scrollController.position.maxScrollExtent - _scrollController.offset;
          _showScrollToBottom = dist > 18.0;
        }
      });
    }
  }

  void _scrollToBottomSmooth() {
    setState(() {
      _autoFollow = true;
      _showScrollToBottom = false;
    });
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    _scrollController
        .animateTo(
      max,
      duration: const Duration(milliseconds: 300),
      curve: CangjieCurves.ease,
    )
        .then((_) {
      if (mounted && _autoFollow) {
        _jumpToBottomSettled(2);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final msgs = widget.conversation.messages;

    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: (_) {
              _pointerDown = true;
            },
            onPointerUp: (_) => _pointerDown = false,
            onPointerCancel: (_) => _pointerDown = false,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _interruptFollowFromUser();
                } else if (notification is ScrollUpdateNotification &&
                    (notification.dragDetails != null || _pointerDown)) {
                  _interruptFollowFromUser();
                }
                return false;
              },
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  if (_autoFollow && _scrollController.hasClients) {
                    final max = _scrollController.position.maxScrollExtent;
                    if ((max - _scrollController.offset).abs() > 0.5) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!mounted ||
                            !_autoFollow ||
                            !_scrollController.hasClients) {
                          return;
                        }
                        _scrollController
                            .jumpTo(_scrollController.position.maxScrollExtent);
                      });
                    }
                  }
                  return false;
                },
                child: ListView.separated(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(
                    15,
                    widget.topPad + 66,
                    15,
                    widget.reservedBottom,
                  ),
                  itemCount: msgs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 22),
                  itemBuilder: (context, index) {
                    final msg = msgs[index];
                    return msg.role == MessageRole.user
                        ? _UserBubbleWidget(message: msg)
                        : _AiMessageWidget(
                            message: msg,
                            controller: c,
                            isLastMessage: index == msgs.length - 1,
                          );
                  },
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: widget.reservedBottom - 10,
          child: IgnorePointer(
            ignoring: !_showScrollToBottom,
            child: AnimatedOpacity(
              opacity: _showScrollToBottom ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: CangjieCurves.ease,
              child: AnimatedScale(
                scale: _showScrollToBottom ? 1.0 : 0.85,
                duration: const Duration(milliseconds: 240),
                curve: CangjieCurves.ease,
                child: SpringTap(
                  onTap: _scrollToBottomSmooth,
                  pressedScale: 0.90,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: CangjieColors.surface.withValues(alpha: 0.96),
                          shape: BoxShape.circle,
                          border: Border.all(color: CangjieColors.line),
                          boxShadow: CangjieShadows.pill,
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 22,
                          color: CangjieColors.t1,
                        ),
                      ),
                      if (c.isSending)
                        Positioned(
                          right: 1,
                          top: 1,
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: CangjieColors.acc,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyStateView extends StatelessWidget {
  final double topInset;
  final ValueChanged<String> onSelectChip;

  const _EmptyStateView({
    super.key,
    required this.topInset,
    required this.onSelectChip,
  });

  static const _chips = [
    (
      '人物关系',
      '找矛盾，补空白',
      '帮我梳理当前小说的主要人物关系，指出目前设定里可能矛盾的地方。',
    ),
    (
      '洪荒开局校验',
      '测试流派常识 + 审毒',
      '我想新开一本洪荒文，按传统洪荒流默认设定帮我先定开局跟脚和紫霄宫前的路线。',
    ),
    (
      '推演高潮',
      '三种结局与代价',
      '推演第一卷的高潮：给我三个不同的结局走向，说明各自的代价。',
    ),
    (
      '检查设定',
      '时间线 / 地理 / 年龄',
      '检查目前的设定冲突：时间线、地理距离、人物年龄三方面。',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bottomPad = constraints.maxHeight < 520 ? 110.0 : 160.0;
        final innerMinH =
            (constraints.maxHeight - topInset - bottomPad).clamp(0.0, double.infinity);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(22, topInset, 22, bottomPad),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: innerMinH),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF23232B), Color(0xFF0B0B0E)],
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.20),
                  blurRadius: 28,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.chat_bubble_outline_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            '把故事交给懂它的助手',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: CangjieColors.t1,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '讨论方案、校准流派设定与漏洞，让 PlotPilot 稳定写章。',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.6,
              color: CangjieColors.t2,
            ),
          ),
          const SizedBox(height: 22),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _chips.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 2.05,
            ),
            itemBuilder: (context, idx) {
              final (title, sub, seed) = _chips[idx];
              return SpringTap(
                onTap: () => onSelectChip(seed),
                pressedScale: 0.965,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: CangjieColors.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: CangjieColors.line),
                    boxShadow: CangjieShadows.card,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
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
                      const SizedBox(height: 3),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: CangjieColors.t3,
                        ),
                      ),
                    ],
                  ),
                ),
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
}

class _UserBubbleWidget extends StatefulWidget {
  final ChatMessage message;

  const _UserBubbleWidget({required this.message});

  @override
  State<_UserBubbleWidget> createState() => _UserBubbleWidgetState();
}

class _UserBubbleWidgetState extends State<_UserBubbleWidget> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final maxBubbleWidth = MediaQuery.sizeOf(context).width * 0.84;
    const textStyle = TextStyle(
      fontSize: 15,
      height: 1.62,
      color: Color(0xFF101014),
    );

    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (widget.message.attachments.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: widget.message.attachments
                    .map(
                      (r) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: CangjieColors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: CangjieColors.line),
                        ),
                        child: Text(
                          r.label,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: CangjieColors.t2,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 6),
            ],
            Container(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
              decoration: const BoxDecoration(
                color: CangjieColors.userBubble,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(19),
                  topRight: Radius.circular(19),
                  bottomLeft: Radius.circular(19),
                  bottomRight: Radius.circular(6),
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textScaler = MediaQuery.textScalerOf(context);
                  final painter = TextPainter(
                    text: TextSpan(
                      text: widget.message.plainText,
                      style: textStyle,
                    ),
                    textDirection: TextDirection.ltr,
                    textScaler: textScaler,
                    maxLines: 5,
                  )..layout(maxWidth: constraints.maxWidth);
                  final overflows = painter.didExceedMaxLines;
                  painter.dispose();
                  final collapsedHeight = textScaler.scale(15) * 1.62 * 5;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedSize(
                        duration: const Duration(milliseconds: 420),
                        curve: CangjieCurves.ease,
                        alignment: Alignment.topLeft,
                        child: Stack(
                          children: [
                            ConstrainedBox(
                              constraints: overflows && !_expanded
                                  ? BoxConstraints(maxHeight: collapsedHeight)
                                  : const BoxConstraints(),
                              child: Text(
                                widget.message.plainText,
                                style: textStyle,
                                overflow: overflows && !_expanded
                                    ? TextOverflow.clip
                                    : TextOverflow.visible,
                              ),
                            ),
                            if (overflows && !_expanded)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 26,
                                child: IgnorePointer(
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color.fromRGBO(231, 231, 234, 0),
                                          CangjieColors.userBubble,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (overflows)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _expanded = !_expanded),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _expanded ? '收起' : '展开',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF5B6472),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                AnimatedRotation(
                                  turns: _expanded ? 0.5 : 0.0,
                                  duration: const Duration(milliseconds: 340),
                                  curve: CangjieCurves.ease,
                                  child: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 16,
                                    color: Color(0xFF5B6472),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Smooth push-up row animation matching `同出丝滑效果.html`
/// (height 0 -> natural over 660ms `cubic-bezier(.22, 1, .36, 1)` + opacity 500ms).
class _SmoothPushRow extends StatefulWidget {
  final Widget child;
  final bool animate;

  const _SmoothPushRow({
    super.key,
    required this.child,
    this.animate = true,
  });

  @override
  State<_SmoothPushRow> createState() => _SmoothPushRowState();
}

class _SmoothPushRowState extends State<_SmoothPushRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;
  late final Animation<double> _heightAnim;
  late final Animation<double> _opacityAnim;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 660),
      value: widget.animate ? 0.0 : 1.0,
    );
    _heightAnim = CurvedAnimation(parent: _ac, curve: CangjieCurves.ease);
    _opacityAnim = CurvedAnimation(
      parent: _ac,
      curve: const Interval(0.0, 0.76, curve: CangjieCurves.ease),
    );
    if (widget.animate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ac.forward();
      });
    }
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate && _ac.value == 1.0) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _ac,
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topLeft,
          heightFactor: _heightAnim.value.clamp(0.0, 1.0),
          child: Opacity(
            opacity: _opacityAnim.value.clamp(0.0, 1.0),
            child: child,
          ),
        ),
      ),
      child: widget.child,
    );
  }
}

class _AiMessageWidget extends StatelessWidget {
  final ChatMessage message;
  final CangjieController controller;
  final bool isLastMessage;

  const _AiMessageWidget({
    required this.message,
    required this.controller,
    this.isLastMessage = false,
  });

  @override
  Widget build(BuildContext context) {
    final segs = message.effectiveSegments;
    final isWaitingForAsk = message.isTyping &&
        isLastMessage &&
        controller.askCardVisible &&
        controller.askQuestions.isNotEmpty &&
        (controller.activeAskConvId == null ||
            controller.activeAskConvId == controller.activeConvId);
    if (message.isTyping && segs.isEmpty) {
      if (isWaitingForAsk) return const SizedBox.shrink();
      return _SmoothPushRow(
        key: ValueKey('${message.id}_typing_only'),
        animate: true,
        child: const _TypingPlaceholder(),
      );
    }

    final totalChars = message.totalAnswerChars;
    final budget = message.streamedChars.clamp(0, totalChars);
    final isStreaming = message.isTyping || budget < totalChars;
    final truncateAtBudget = budget < totalChars;
    var remainingBudget = budget;
    var lastContentSegIdx = -1;
    for (var sIdx = segs.length - 1; sIdx >= 0; sIdx--) {
      if (segs[sIdx].traces.isNotEmpty || segs[sIdx].blocks.isNotEmpty) {
        lastContentSegIdx = sIdx;
        break;
      }
    }

    final children = <Widget>[];
    for (var sIdx = 0; sIdx < segs.length; sIdx++) {
      final seg = segs[sIdx];
      final segEmpty = seg.traces.isEmpty && seg.blocks.isEmpty;
      if (segEmpty) continue;
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: 14));
      }
      for (final trace in seg.traces) {
        children.add(
          _SmoothPushRow(
            key: ValueKey('trace_push_${trace.id}'),
            animate: message.isTyping,
            child: _TraceRowWidget(
              trace: trace,
              onToggle: () => controller.toggleTraceOpen(message, trace.id),
              onTranslate: trace.kind == TraceKind.thinking
                  ? controller.translateThinkingText
                  : null,
            ),
          ),
        );
      }
      if (seg.traces.isNotEmpty && seg.blocks.isNotEmpty) {
        children.add(const SizedBox(height: 6));
      }
      if (seg.blocks.isNotEmpty) {
        final segChars = ChatMessage.countAnswerChars(seg.blocks);
        final segBudget = remainingBudget.clamp(0, segChars);
        remainingBudget -= segBudget;
        children.add(
          _AnswerBodyWidget(
            messageId: '${message.id}_seg_$sIdx',
            blocks: seg.blocks,
            charBudget: segBudget,
            showCaret: isStreaming &&
                !isWaitingForAsk &&
                sIdx == lastContentSegIdx,
            truncateAtBudget: truncateAtBudget,
            animateBlocks: message.isTyping,
            onToast: controller.showToast,
          ),
        );
      }
    }

    if (message.planCard != null) {
      final card = message.planCard!;
      children.add(
        _SmoothPushRow(
          key: ValueKey('${message.id}_plan_${card.planId}'),
          animate: message.isTyping,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _InlinePlanCardWidget(
              card: card,
              isCommitting: controller.committingPlanId == card.planId,
              onOpenDetail: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PlanBlueprintPage(
                    controller: controller,
                    card: card,
                  ),
                ),
              ),
              onApprove: () => controller.commitPlanCard(card),
            ),
          ),
        ),
      );
    }

    final hasStreamingTrace = message.traces.any((t) => t.isStreaming);
    final lastSeg = message.segments.isEmpty ? null : message.segments.last;
    final hasActiveAnswer = lastSeg != null && lastSeg.blocks.isNotEmpty;
    if (message.isTyping && !isWaitingForAsk && !hasStreamingTrace && !hasActiveAnswer) {
      children.add(
        _SmoothPushRow(
          key: ValueKey('${message.id}_typing_tail'),
          animate: true,
          child: const Padding(
            padding: EdgeInsets.only(top: 6),
            child: _TypingPlaceholder(),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _InlinePlanCardWidget extends StatelessWidget {
  final PlanCardAttachment card;
  final bool isCommitting;
  final VoidCallback onOpenDetail;
  final VoidCallback onApprove;

  const _InlinePlanCardWidget({
    required this.card,
    required this.isCommitting,
    required this.onOpenDetail,
    required this.onApprove,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpenDetail,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        decoration: BoxDecoration(
          color: const Color(0xFFFDFCFB),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: card.committed
                ? CangjieColors.acc.withValues(alpha: 0.35)
                : const Color(0xFFE3E0D8),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(20, 22, 30, 0.04),
              blurRadius: 12,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 16,
                  color: card.committed ? CangjieColors.accText : const Color(0xFF43434E),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    card.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: CangjieColors.t1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: CangjieColors.t3,
                ),
              ],
            ),
            if (card.summary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                card.summary,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.6,
                  height: 1.48,
                  color: CangjieColors.t2,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                SpringTap(
                  onTap: isCommitting
                      ? () {}
                      : (card.committed ? null : onApprove),
                  pressedScale: 0.96,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                    decoration: BoxDecoration(
                      color: card.committed
                          ? CangjieColors.accBg
                          : const Color(0xFFD0522A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: isCommitting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            card.committed ? '已批准写入 PlotPilot ✓' : '批准并一键入库',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: card.committed ? CangjieColors.accText : Colors.white,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    '点卡片展开全貌 · 有意见可直接发消息',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.2, color: CangjieColors.t3),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TypingPlaceholder extends StatefulWidget {
  const _TypingPlaceholder();

  @override
  State<_TypingPlaceholder> createState() => _TypingPlaceholderState();
}

class _TypingPlaceholderState extends State<_TypingPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat();
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      child: Row(
        children: [
          const CangjieIcon(
            'think_sparkle',
            size: 15,
            color: Color(0xFFA0A0AB),
          ),
          const SizedBox(width: 8),
          const Text(
            '思考',
            style: TextStyle(fontSize: 13, color: Color(0xFF6B6B77)),
          ),
          const SizedBox(width: 8),
          const Text(
            '正在推演 ',
            style: TextStyle(fontSize: 12.5, color: Color(0xFFA9A9B4)),
          ),
          AnimatedBuilder(
            animation: _ac,
            builder: (_, _) {
              return Row(
                children: List.generate(3, (i) {
                  final phase = ((_ac.value - i * 0.15) % 1.0 + 1.0) % 1.0;
                  final bump = phase < 0.4 ? sin(phase / 0.4 * pi) : 0.0;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Transform.translate(
                      offset: Offset(0, -2.0 * bump),
                      child: Opacity(
                        opacity: 0.35 + 0.65 * bump,
                        child: Container(
                          width: 4.5,
                          height: 4.5,
                          decoration: const BoxDecoration(
                            color: Color(0xFFB6B6C0),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CappedScrollPane extends StatefulWidget {
  final double maxHeight;
  final Widget child;
  final bool autoFollowBottom;
  final bool resetToBottomTrigger;
  final bool contentChanged;
  final Color fadeColor;
  final Color fadeTransparentColor;

  const _CappedScrollPane({
    required this.maxHeight,
    required this.child,
    this.autoFollowBottom = false,
    this.resetToBottomTrigger = false,
    this.contentChanged = false,
    this.fadeColor = CangjieColors.bg,
    this.fadeTransparentColor = const Color.fromRGBO(244, 244, 246, 0),
  });

  @override
  State<_CappedScrollPane> createState() => _CappedScrollPaneState();
}

class _CappedScrollPaneState extends State<_CappedScrollPane> {
  final ScrollController _controller = ScrollController();
  bool _atEnd = true;
  bool _autoFollow = true;
  bool _pointerDown = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncAtEnd);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncAtEnd());
  }

  void _syncAtEnd() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final end = pos.maxScrollExtent - pos.pixels <= 3.0;
    if (end != _atEnd) {
      setState(() => _atEnd = end);
    }
    if (_pointerDown && !end) {
      _autoFollow = false;
    } else if (end && !_autoFollow) {
      _autoFollow = true;
    }
  }

  @override
  void didUpdateWidget(covariant _CappedScrollPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetToBottomTrigger && !oldWidget.resetToBottomTrigger) {
      _autoFollow = true;
    }
    if (widget.autoFollowBottom &&
        (widget.resetToBottomTrigger || widget.contentChanged) &&
        _autoFollow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients || !_autoFollow) return;
        _controller.jumpTo(_controller.position.maxScrollExtent);
        _syncAtEnd();
      });
    } else if (widget.contentChanged || widget.resetToBottomTrigger) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncAtEnd());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncAtEnd);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncAtEnd());
          return false;
        },
        child: Stack(
          children: [
            Listener(
              onPointerDown: (_) => _pointerDown = true,
              onPointerUp: (_) => _pointerDown = false,
              onPointerCancel: (_) => _pointerDown = false,
              child: Scrollbar(
                controller: _controller,
                thickness: 3,
                radius: const Radius.circular(2),
                child: SingleChildScrollView(
                  controller: _controller,
                  padding: const EdgeInsets.only(right: 8),
                  child: widget.child,
                ),
              ),
            ),
            if (!_atEnd)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 22,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          widget.fadeTransparentColor,
                          widget.fadeColor,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TraceRowWidget extends StatefulWidget {
  final TraceEntry trace;
  final VoidCallback onToggle;
  final Future<String?> Function(String)? onTranslate;

  const _TraceRowWidget({
    required this.trace,
    required this.onToggle,
    this.onTranslate,
  });

  @override
  State<_TraceRowWidget> createState() => _TraceRowWidgetState();
}

class _TraceRowWidgetState extends State<_TraceRowWidget> {
  bool _justOpened = false;
  bool _contentGrew = false;
  String? _translatedText;
  bool _showingTranslated = false;
  bool _translating = false;

  @override
  void didUpdateWidget(covariant _TraceRowWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _justOpened = !oldWidget.trace.isOpen && widget.trace.isOpen;
    final oldLen = (oldWidget.trace.thinkContent?.length ?? 0) +
        (oldWidget.trace.toolInput?.length ?? 0) +
        (oldWidget.trace.toolOutput?.length ?? 0);
    final newLen = (widget.trace.thinkContent?.length ?? 0) +
        (widget.trace.toolInput?.length ?? 0) +
        (widget.trace.toolOutput?.length ?? 0);
    _contentGrew = newLen != oldLen;
  }

  Widget _leadingIcon(bool open) {
    Widget mainIcon;
    switch (widget.trace.kind) {
      case TraceKind.thinking:
        mainIcon = const CangjieIcon(
          'think_sparkle',
          size: 15,
          color: Color(0xFFA0A0AB),
        );
        break;
      case TraceKind.tool:
        mainIcon = const Icon(
          Icons.build_outlined,
          size: 14,
          color: Color(0xFFA0A0AB),
        );
        break;
      case TraceKind.completed:
        mainIcon = const Icon(
          Icons.check_circle_outline_rounded,
          size: 15,
          color: Color(0xFFA0A0AB),
        );
        break;
    }

    return SizedBox(
      width: 15,
      height: 15,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedOpacity(
            opacity: open ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 240),
            child: AnimatedRotation(
              turns: open ? 0.22 : 0.0,
              duration: const Duration(milliseconds: 380),
              curve: CangjieCurves.ease,
              child: mainIcon,
            ),
          ),
          AnimatedOpacity(
            opacity: open ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 260),
            child: AnimatedRotation(
              turns: open ? 0.0 : -0.25,
              duration: const Duration(milliseconds: 380),
              curve: CangjieCurves.ease,
              child: const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: Color(0xFF74747F),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.trace.isOpen;
    final isTool = widget.trace.kind == TraceKind.tool;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            child: Row(
              children: [
                _leadingIcon(open),
                const SizedBox(width: 8),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 240),
                  style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 0.1,
                    color: open
                        ? const Color(0xFF1C1C23)
                        : const Color(0xFF6B6B77),
                  ),
                  child: Text(widget.trace.title),
                ),
                const SizedBox(width: 8),
                if (widget.trace.kind == TraceKind.completed) ...[
                  AnimatedOpacity(
                    opacity: open ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 240),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(0, 0, 0, 0.05),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${widget.trace.completedTasks.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF8A8A95),
                        ),
                      ),
                    ),
                  ),
                ] else if (widget.trace.kind == TraceKind.thinking &&
                    widget.trace.isStreaming) ...[
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: open ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 240),
                      child: _ThinkingLedTicker(
                        text: widget.trace.thinkContent ?? widget.trace.excerpt,
                      ),
                    ),
                  ),
                ] else if (widget.trace.excerpt.isNotEmpty || isTool) ...[
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: open ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 320),
                      child: Text(
                        widget.trace.toolOutput == null && isTool
                            ? '执行中… ${widget.trace.excerpt}'.trim()
                            : (widget.trace.kind == TraceKind.thinking &&
                                    !widget.trace.isStreaming &&
                                    widget.trace.excerpt == '开始推演…'
                                ? '已完成思考'
                                : widget.trace.excerpt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: isTool ? 'monospace' : null,
                          fontSize: isTool ? 11.5 : 12.5,
                          color: isTool
                              ? const Color(0xFFB0AEB8)
                              : const Color(0xFFA9A9B4),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SmoothFold(
          open: open,
          child: _buildFoldBody(),
        ),
      ],
    );
  }

  Widget _buildFoldBody() {
    switch (widget.trace.kind) {
      case TraceKind.thinking:
        final thinkText = widget.trace.thinkContent ?? '';
        final displayText =
            (_showingTranslated && (_translatedText?.isNotEmpty ?? false))
                ? _translatedText!
                : thinkText;
        final canTranslate = !widget.trace.isStreaming &&
            thinkText.trim().isNotEmpty &&
            widget.onTranslate != null;
        final useChunkedList = displayText.length > 2400;
        final style = const TextStyle(
          fontSize: 13,
          height: 1.75,
          color: Color(0xFF41414B),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(25, 1, 2, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (useChunkedList)
                _ChunkedThinkingList(
                  text: displayText,
                  maxHeight: 13.0 * 1.75 * 6,
                  style: style,
                  autoFollowBottom: widget.trace.isStreaming,
                )
              else
                _CappedScrollPane(
                  maxHeight: 13.0 * 1.75 * 6,
                  autoFollowBottom: widget.trace.isStreaming,
                  resetToBottomTrigger: widget.trace.isOpen && _justOpened,
                  contentChanged: _contentGrew,
                  child: Text(
                    displayText.isEmpty && widget.trace.isStreaming
                        ? '正在生成思考内容…'
                        : displayText,
                    style: style,
                  ),
                ),
              if (canTranslate) ...[
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: () async {
                    if (_translating) return;
                    if (_translatedText != null) {
                      setState(() => _showingTranslated = !_showingTranslated);
                      return;
                    }
                    setState(() => _translating = true);
                    final res = await widget.onTranslate!(thinkText);
                    if (!mounted) return;
                    setState(() {
                      _translating = false;
                      if (res != null && res.trim().isNotEmpty) {
                        _translatedText = res.trim();
                        _showingTranslated = true;
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(0, 0, 0, 0.045),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _translating
                          ? '翻译中…'
                          : (_showingTranslated ? '查看原文' : '译为中文'),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF6B6B77),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      case TraceKind.tool:
        return Padding(
          padding: const EdgeInsets.fromLTRB(23, 2, 2, 12),
          child: Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: Color.fromRGBO(0, 0, 0, 0.085)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 4, bottom: 6),
                  child: Text(
                    '输入',
                    style: TextStyle(fontSize: 10.5, color: Color(0xFFA3A3AE)),
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(20, 22, 30, 0.055),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color.fromRGBO(20, 22, 30, 0.035),
                    ),
                  ),
                  child: _CappedScrollPane(
                    maxHeight: 11.5 * 1.65 * 8,
                    resetToBottomTrigger: widget.trace.isOpen && _justOpened,
                    contentChanged: _contentGrew,
                    fadeColor: const Color(0xFFE7E7EA),
                    fadeTransparentColor: const Color(0x00E7E7EA),
                    child: Text(
                      widget.trace.toolInput ?? '',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        height: 1.65,
                        color: Color(0xFF3D3D47),
                      ),
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 6),
                  padding: const EdgeInsets.only(top: 10),
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: Color.fromRGBO(0, 0, 0, 0.07)),
                    ),
                  ),
                  child: const Text(
                    '输出',
                    style: TextStyle(fontSize: 10.5, color: Color(0xFFA3A3AE)),
                  ),
                ),
                _CappedScrollPane(
                  maxHeight: 12.5 * 1.65 * 8,
                  resetToBottomTrigger: widget.trace.isOpen && _justOpened,
                  contentChanged: _contentGrew,
                  child: Text(
                    widget.trace.toolOutput ?? '',
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.65,
                      color: Color(0xFF4B4B56),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      case TraceKind.completed:
        return Padding(
          padding: const EdgeInsets.fromLTRB(25, 4, 2, 10),
          child: Column(
            children: widget.trace.completedTasks
                .map(
                  (task) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 16,
                          height: 16,
                          margin: const EdgeInsets.only(top: 2),
                          decoration: const BoxDecoration(
                            color: Color.fromRGBO(18, 165, 148, 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 11,
                            color: CangjieColors.acc,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            task,
                            style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: Color(0xFF2B2B33),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        );
    }
  }
}

/// Chunked scrollable list for very long thinking text (>2400 chars) so
/// streaming updates only lay out visible paragraphs instead of one giant Text.
class _ChunkedThinkingList extends StatefulWidget {
  final String text;
  final double maxHeight;
  final TextStyle style;
  final bool autoFollowBottom;

  const _ChunkedThinkingList({
    required this.text,
    required this.maxHeight,
    required this.style,
    required this.autoFollowBottom,
  });

  @override
  State<_ChunkedThinkingList> createState() => _ChunkedThinkingListState();
}

class _ChunkedThinkingListState extends State<_ChunkedThinkingList> {
  final ScrollController _sc = ScrollController();
  List<String> _chunks = const [];
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _rechunk();
  }

  @override
  void didUpdateWidget(covariant _ChunkedThinkingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != _lastText) {
      _rechunk();
      if (widget.autoFollowBottom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _sc.hasClients) {
            _sc.jumpTo(_sc.position.maxScrollExtent);
          }
        });
      }
    }
  }

  void _rechunk() {
    _lastText = widget.text;
    final rawLines = widget.text.split('\n');
    final buf = StringBuffer();
    final out = <String>[];
    for (final line in rawLines) {
      if (buf.length > 0 && buf.length + line.length > 360) {
        out.add(buf.toString());
        buf.clear();
      }
      if (buf.isNotEmpty) buf.writeln();
      buf.write(line);
    }
    if (buf.isNotEmpty) out.add(buf.toString());
    _chunks = out.isEmpty ? [widget.text] : out;
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: Scrollbar(
        controller: _sc,
        child: ListView.builder(
          controller: _sc,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: _chunks.length,
          itemBuilder: (context, index) => Text(
            _chunks[index],
            style: widget.style,
          ),
        ),
      ),
    );
  }
}

/// Right-to-left LED ticker marquee for live streaming thinking summary;
/// velocity scales smoothly with live thinking token throughput.
class _ThinkingLedTicker extends StatefulWidget {
  final String text;

  const _ThinkingLedTicker({required this.text});

  @override
  State<_ThinkingLedTicker> createState() => _ThinkingLedTickerState();
}

class _ThinkingLedTickerState extends State<_ThinkingLedTicker>
    with SingleTickerProviderStateMixin {
  static final RegExp _wsRe = RegExp(r'\s+');
  static const TextStyle _style = TextStyle(
    fontSize: 12.5,
    height: 1.3,
    color: Color(0xFFA2A2AE),
  );
  static const LinearGradient _fadeGradient = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    stops: [0.0, 0.08, 0.94, 1.0],
    colors: [
      Color(0x00000000),
      Color(0xFF000000),
      Color(0xFF000000),
      Color(0x22000000),
    ],
  );

  late final Ticker _ticker;
  final ValueNotifier<double> _scrollX = ValueNotifier<double>(0.0);
  Duration _lastElapsed = Duration.zero;
  double _measuredTextW = 0.0;
  double _viewportW = 0.0;
  double _speedPxPerSec = 82.0;
  String _singleLine = '推演中…';
  int _lastRawLen = 0;
  DateTime _lastDeltaAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _syncText(widget.text);
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant _ThinkingLedTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) {
      _syncText(widget.text);
    }
  }

  void _syncText(String raw) {
    // Tail-slice raw text BEFORE regex normalization to avoid O(N) scans on 50k+ CoT.
    final tail = raw.length > 640 ? raw.substring(raw.length - 640) : raw;
    final normalized = tail.replaceAll(_wsRe, ' ').trim();
    final sliced = normalized.length > 420
        ? normalized.substring(normalized.length - 420)
        : normalized;
    final nextLine = sliced.isEmpty ? '开始推演…' : sliced;
    final now = DateTime.now();
    final deltaChars = (raw.length - _lastRawLen).clamp(0, 5000);
    _lastRawLen = raw.length;
    final dtSec =
        max(0.03, now.difference(_lastDeltaAt).inMilliseconds / 1000.0);
    _lastDeltaAt = now;
    if (deltaChars > 0) {
      final charsPerSec = deltaChars / dtSec;
      final targetSpeed = (72.0 + charsPerSec * 14.0).clamp(72.0, 420.0);
      _speedPxPerSec = _speedPxPerSec * 0.55 + targetSpeed * 0.45;
    }
    if (nextLine != _singleLine) {
      _singleLine = nextLine;
      final tp = TextPainter(
        text: TextSpan(text: _singleLine, style: _style),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      _measuredTextW = tp.width;
      tp.dispose();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (_lastElapsed == Duration.zero)
        ? 0.016
        : ((elapsed - _lastElapsed).inMicroseconds / 1000000.0)
            .clamp(0.001, 0.05);
    _lastElapsed = elapsed;

    final overflow = max(0.0, _measuredTextW - _viewportW);
    final cur = _scrollX.value;
    if (overflow > cur + 0.5) {
      final backlog = overflow - cur;
      final effectiveSpeed = max(_speedPxPerSec, backlog * 3.2);
      final next = min(overflow, cur + effectiveSpeed * dt);
      if ((next - cur).abs() > 0.2 && mounted) {
        _scrollX.value = next;
      }
    } else if ((_speedPxPerSec - 76.0).abs() > 2.0) {
      _speedPxPerSec = max(76.0, _speedPxPerSec - 120.0 * dt);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scrollX.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportW = constraints.maxWidth.isFinite ? constraints.maxWidth : 180.0;
        return RepaintBoundary(
          child: SizedBox(
            height: 18,
            child: ShaderMask(
              shaderCallback: (bounds) => _fadeGradient.createShader(bounds),
              blendMode: BlendMode.dstIn,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: 0,
                  maxWidth: double.infinity,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _scrollX,
                    builder: (context, scrollVal, child) {
                      final double dx;
                      if (_singleLine == '开始推演…') {
                        dx = 0.0;
                      } else if (_measuredTextW <= _viewportW) {
                        dx = _viewportW - _measuredTextW;
                      } else {
                        final maxScroll = _measuredTextW - _viewportW;
                        dx = -scrollVal.clamp(0.0, maxScroll);
                      }
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: RepaintBoundary(
                      child: Text(
                        _singleLine,
                        softWrap: false,
                        maxLines: 1,
                        style: _style,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

bool _isWordBoundaryChar(String ch) =>
    RegExp(r'[A-Za-z0-9_]').hasMatch(ch);

/// Inline Markdown span parser rendering bold, italic, code, strikethrough, and links.
List<InlineSpan> _buildMarkdownSpans(
  String rawText,
  TextStyle baseStyle,
  ValueChanged<String> onToast, {
  int depth = 0,
}) {
  final text = rawText.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  if (depth >= 3) {
    return [TextSpan(text: text, style: baseStyle)];
  }
  final spans = <InlineSpan>[];
  final tokenRe = RegExp(
    r'(\*\*\*[^*\n]+\*\*\*|\*\*[^*\n]+\*\*|__[^_\n]+__|\*[^*\n]+\*|_[^_\n]+_|~~[^~\n]+~~|`[^`\n]+`|\[[^\]]+\]\([^)\s]+\))',
  );
  var cursor = 0;
  for (final m in tokenRe.allMatches(text)) {
    final tok = m.group(0)!;
    // Skip intraword underscores like `pp_list_novels` or `p_1797061357597`.
    if (tok.startsWith('_') && !tok.startsWith('__')) {
      final before = m.start > 0 ? text.substring(m.start - 1, m.start) : '';
      final after = m.end < text.length ? text.substring(m.end, m.end + 1) : '';
      if ((before.isNotEmpty && _isWordBoundaryChar(before)) ||
          (after.isNotEmpty && _isWordBoundaryChar(after))) {
        continue;
      }
    }
    if (m.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, m.start)));
    }
    if (tok.startsWith('***') && tok.endsWith('***') && tok.length > 6) {
      final innerStyle = baseStyle.copyWith(
        fontWeight: FontWeight.w700,
        fontStyle: FontStyle.italic,
      );
      spans.add(TextSpan(
        style: innerStyle,
        children: _buildMarkdownSpans(
          tok.substring(3, tok.length - 3),
          innerStyle,
          onToast,
          depth: depth + 1,
        ),
      ));
    } else if ((tok.startsWith('**') && tok.endsWith('**') && tok.length > 4) ||
        (tok.startsWith('__') && tok.endsWith('__') && tok.length > 4)) {
      final innerStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
      spans.add(TextSpan(
        style: innerStyle,
        children: _buildMarkdownSpans(
          tok.substring(2, tok.length - 2),
          innerStyle,
          onToast,
          depth: depth + 1,
        ),
      ));
    } else if ((tok.startsWith('*') && tok.endsWith('*') && tok.length > 2) ||
        (tok.startsWith('_') && tok.endsWith('_') && tok.length > 2)) {
      final innerStyle = baseStyle.copyWith(fontStyle: FontStyle.italic);
      spans.add(TextSpan(
        style: innerStyle,
        children: _buildMarkdownSpans(
          tok.substring(1, tok.length - 1),
          innerStyle,
          onToast,
          depth: depth + 1,
        ),
      ));
    } else if (tok.startsWith('~~') && tok.endsWith('~~') && tok.length > 4) {
      final innerStyle = baseStyle.copyWith(
        decoration: TextDecoration.lineThrough,
        color: CangjieColors.t3,
      );
      spans.add(TextSpan(
        style: innerStyle,
        children: _buildMarkdownSpans(
          tok.substring(2, tok.length - 2),
          innerStyle,
          onToast,
          depth: depth + 1,
        ),
      ));
    } else if (tok.startsWith('`') && tok.endsWith('`') && tok.length > 2) {
      spans.add(TextSpan(
        text: ' ${tok.substring(1, tok.length - 1)} ',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: (baseStyle.fontSize ?? 15) * 0.86,
          color: const Color(0xFF1E293B),
          backgroundColor: const Color(0x110B0B0E),
        ),
      ));
    } else if (tok.startsWith('[')) {
      final linkMatch = RegExp(r'^\[([^\]]+)\]\(([^)]+)\)$').firstMatch(tok);
      if (linkMatch != null) {
        final label = linkMatch.group(1)!;
        final url = linkMatch.group(2)!;
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: () {
              Clipboard.setData(ClipboardData(text: url));
              onToast('已复制链接：$url');
            },
            child: Text(
              label,
              style: baseStyle.copyWith(
                color: CangjieColors.accText,
                decoration: TextDecoration.underline,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ));
      } else {
        spans.add(TextSpan(text: tok));
      }
    }
    cursor = m.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  if (spans.isEmpty) {
    spans.add(TextSpan(text: text));
  }
  return spans;
}

Widget _markdownRichText(
  String text,
  TextStyle style,
  ValueChanged<String> onToast,
) {
  return Text.rich(
    TextSpan(
      style: style,
      children: _buildMarkdownSpans(text, style, onToast),
    ),
  );
}

class _AnswerBodyWidget extends StatelessWidget {
  final String messageId;
  final List<AnswerBlock> blocks;
  final int charBudget;
  final bool showCaret;
  final bool truncateAtBudget;
  final bool animateBlocks;
  final ValueChanged<String> onToast;

  const _AnswerBodyWidget({
    required this.messageId,
    required this.blocks,
    required this.charBudget,
    required this.showCaret,
    required this.truncateAtBudget,
    required this.animateBlocks,
    required this.onToast,
  });

  @override
  Widget build(BuildContext context) {
    var remaining = charBudget;
    final widgets = <Widget>[];

    String take(String src) {
      if (remaining <= 0) return '';
      if (remaining >= src.length) {
        remaining -= src.length;
        return src;
      }
      var end = remaining;
      if (end > 0 && end < src.length) {
        final code = src.codeUnitAt(end - 1);
        if (code >= 0xD800 && code <= 0xDBFF) end--;
      }
      final slice = src.substring(0, end);
      remaining = 0;
      return slice;
    }

    Widget wrapBlock(int idx, Widget child) {
      return _SmoothPushRow(
        key: ValueKey('${messageId}_blk_$idx'),
        animate: animateBlocks,
        child: child,
      );
    }

    for (var i = 0; i < blocks.length; i++) {
      if (remaining <= 0 && truncateAtBudget) break;
      final b = blocks[i];
      switch (b.type) {
        case AnswerBlockType.heading:
          final t = take(b.text);
          if (t.isNotEmpty) {
            final fs = b.headingLevel <= 1
                ? 18.0
                : (b.headingLevel == 2 ? 16.5 : 15.2);
            widgets.add(wrapBlock(
              i,
              SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 2 : 16, bottom: 8),
                  child: _markdownRichText(
                    t,
                    TextStyle(
                      fontSize: fs,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                      color: CangjieColors.t1,
                    ),
                    onToast,
                  ),
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.paragraph:
        case AnswerBlockType.tail:
          final t = take(b.text);
          if (t.isNotEmpty) {
            widgets.add(wrapBlock(
              i,
              Padding(
                padding: const EdgeInsets.only(bottom: 11),
                child: _markdownRichText(
                  t,
                  TextStyle(
                    fontSize: 15,
                    height: 1.72,
                    color: b.type == AnswerBlockType.tail
                        ? const Color(0xFF6B6B77)
                        : const Color(0xFF17171C),
                  ),
                  onToast,
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.quote:
          final t = take(b.text);
          if (t.isNotEmpty) {
            widgets.add(wrapBlock(
              i,
              Container(
                margin: const EdgeInsets.only(top: 2, bottom: 12),
                padding: const EdgeInsets.fromLTRB(13, 9, 12, 9),
                decoration: BoxDecoration(
                  color: const Color(0x0A101014),
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(10),
                  ),
                  border: const Border(
                    left: BorderSide(color: CangjieColors.acc, width: 3),
                  ),
                ),
                child: _markdownRichText(
                  t,
                  const TextStyle(
                    fontSize: 14,
                    height: 1.65,
                    color: Color(0xFF3E3E48),
                  ),
                  onToast,
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.code:
          final t = take(b.text);
          widgets.add(wrapBlock(
            i,
            Container(
              margin: const EdgeInsets.only(top: 4, bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F1F4),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: CangjieColors.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                    decoration: const BoxDecoration(
                      color: Color(0xFFE7E8EC),
                      border: Border(bottom: BorderSide(color: CangjieColors.line)),
                    ),
                    child: Row(
                      children: [
                        Text(
                          (b.codeLanguage != null && b.codeLanguage!.isNotEmpty)
                              ? b.codeLanguage!
                              : 'code',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: CangjieColors.t2,
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: b.text));
                            onToast('代码已复制');
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.copy_rounded,
                                    size: 13, color: CangjieColors.t2),
                                SizedBox(width: 4),
                                Text(
                                  '复制',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: CangjieColors.t2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    child: Text(
                      t,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.5,
                        height: 1.6,
                        color: Color(0xFF1F2329),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ));
          break;
        case AnswerBlockType.divider:
          widgets.add(wrapBlock(
            i,
            Container(
              height: 1,
              margin: const EdgeInsets.symmetric(vertical: 12),
              color: const Color.fromRGBO(0, 0, 0, 0.08),
            ),
          ));
          break;
        case AnswerBlockType.bulletList:
          final itemRows = <Widget>[];
          for (final item in b.items) {
            final t = take(item);
            if (t.isEmpty) break;
            itemRows.add(
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 10, right: 10),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color.fromRGBO(0, 0, 0, 0.30),
                          shape: BoxShape.circle,
                        ),
                        child: SizedBox(width: 4.5, height: 4.5),
                      ),
                    ),
                    Expanded(
                      child: _markdownRichText(
                        t,
                        const TextStyle(
                          fontSize: 15,
                          height: 1.72,
                          color: Color(0xFF17171C),
                        ),
                        onToast,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          if (itemRows.isNotEmpty) {
            widgets.add(wrapBlock(
              i,
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: itemRows,
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.steps:
          final stepRows = <Widget>[];
          for (var sIdx = 0; sIdx < b.items.length; sIdx++) {
            final t = take(b.items[sIdx]);
            if (t.isEmpty) break;
            stepRows.add(
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      margin: const EdgeInsets.only(top: 4, right: 8),
                      decoration: const BoxDecoration(
                        color: Color.fromRGBO(0, 0, 0, 0.06),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${sIdx < b.stepNumbers.length ? b.stepNumbers[sIdx] : sIdx + 1}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF56565F),
                        ),
                      ),
                    ),
                    Expanded(
                      child: _markdownRichText(
                        t,
                        const TextStyle(
                          fontSize: 15,
                          height: 1.72,
                          color: Color(0xFF17171C),
                        ),
                        onToast,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          if (stepRows.isNotEmpty) {
            widgets.add(wrapBlock(
              i,
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: stepRows,
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.prose:
          final visibleParas = <String>[];
          for (final p in b.items) {
            final t = take(p);
            if (t.isNotEmpty) visibleParas.add(t);
          }
          if (visibleParas.isNotEmpty) {
            widgets.add(wrapBlock(
              i,
              Container(
                margin: const EdgeInsets.only(top: 4, bottom: 14),
                padding: const EdgeInsets.symmetric(
                  horizontal: 17,
                  vertical: 15,
                ),
                decoration: BoxDecoration(
                  color: CangjieColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: CangjieColors.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: visibleParas
                      .map(
                        (p) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _markdownRichText(
                            p,
                            cangjieSerifStyle(
                              fontSize: 15,
                              height: 2.0,
                              color: const Color(0xFF1B1B21),
                            ),
                            onToast,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ));
          }
          break;
        case AnswerBlockType.table:
          for (final row in b.tableRows) {
            for (final cell in row) {
              take(cell);
            }
          }
          widgets.add(wrapBlock(
            i,
            _TableBlockCard(block: b, onToast: onToast),
          ));
          break;
      }
    }

    if (showCaret) {
      widgets.add(const _BlinkingCaret());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }
}

class _BlinkingCaret extends StatefulWidget {
  const _BlinkingCaret();

  @override
  State<_BlinkingCaret> createState() => _BlinkingCaretState();
}

class _BlinkingCaretState extends State<_BlinkingCaret>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac;

  @override
  void initState() {
    super.initState();
    _ac = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: FadeTransition(
        opacity: _ac,
        child: Container(
          width: 2,
          height: 16,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            color: const Color(0xFFB9B9C4),
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }
}

class _TableBlockCard extends StatelessWidget {
  final AnswerBlock block;
  final ValueChanged<String> onToast;

  const _TableBlockCard({required this.block, required this.onToast});

  String _toMarkdown() {
    final buf = StringBuffer();
    if (block.tableHeaders.isNotEmpty) {
      buf.writeln('| ${block.tableHeaders.join(' | ')} |');
      buf.writeln('| ${block.tableHeaders.map((_) => '---').join(' | ')} |');
    }
    for (final row in block.tableRows) {
      buf.writeln('| ${row.join(' | ')} |');
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final headers = block.tableHeaders;
    final rows = block.tableRows;
    if (headers.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 12),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.line),
        boxShadow: CangjieShadows.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(13, 6, 8, 6),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: CangjieColors.line)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    block.tableTitle ?? '结构表',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: CangjieColors.t2,
                    ),
                  ),
                ),
                _BarIconBtn(
                  icon: Icons.copy_rounded,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _toMarkdown()));
                    onToast('表格已复制');
                  },
                ),
                _BarIconBtn(
                  icon: Icons.download_rounded,
                  onTap: () async {
                    try {
                      final res = await SharePlus.instance.share(
                        ShareParams(
                          text: _toMarkdown(),
                          subject: block.tableTitle ?? '仓颉表格导出',
                        ),
                      );
                      if (res.status == ShareResultStatus.success) {
                        onToast('已导出为 Markdown');
                      }
                    } catch (e) {
                      onToast('导出失败：$e');
                    }
                  },
                ),
                _BarIconBtn(
                  icon: Icons.open_in_full_rounded,
                  onTap: () => _openFullscreen(context),
                ),
                _BarIconBtn(
                  icon: Icons.share_outlined,
                  onTap: () async {
                    try {
                      await SharePlus.instance.share(
                        ShareParams(text: _toMarkdown()),
                      );
                    } catch (e) {
                      onToast('分享失败：$e');
                    }
                  },
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final maxW = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 340.0;
              final naturalWidths = _estimateColumnWidths(headers, rows);
              final totalNatural = naturalWidths.fold<double>(0, (a, b) => a + b);
              // Keep <=3-column Markdown tables fitted cleanly to 100% of card width
              // so right-edge text wraps cleanly inside the viewport instead of clipping.
              final fitsViewport = headers.length <= 3
                  ? maxW >= headers.length * 72.0
                  : totalNatural <= maxW;

              if (fitsViewport) {
                final columnWidths = _computeFlexColumnWidths(
                  naturalWidths: naturalWidths,
                  maxW: maxW,
                );
                return SizedBox(
                  width: maxW,
                  child: _buildResponsiveTable(
                    headers: headers,
                    rows: rows,
                    columnWidths: columnWidths,
                  ),
                );
              }

              final columnWidths = <int, TableColumnWidth>{
                for (var c = 0; c < headers.length; c++)
                  c: FixedColumnWidth(naturalWidths[c]),
              };
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: maxW),
                  child: _buildResponsiveTable(
                    headers: headers,
                    rows: rows,
                    columnWidths: columnWidths,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  List<double> _estimateColumnWidths(
    List<String> headers,
    List<List<String>> rows,
  ) {
    double visualTextWidth(String raw) {
      final clean = raw
          .replaceAll(RegExp(r'\*\*|\*|`|~~|__|_'), '')
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
      var maxLine = 0.0;
      for (final line in clean.split('\n')) {
        var lineW = 0.0;
        for (final rune in line.runes) {
          lineW += rune > 0x2E80 ? 13.5 : 7.5;
        }
        if (lineW > maxLine) maxLine = lineW;
      }
      return maxLine + 26.0;
    }

    final colCount = headers.length;
    final widths = List<double>.filled(colCount, 88.0);
    for (var c = 0; c < colCount; c++) {
      var w = visualTextWidth(headers[c]);
      for (final r in rows) {
        if (c < r.length) {
          final cellW = visualTextWidth(r[c]);
          if (cellW > w) w = cellW;
        }
      }
      // First/label column stays compact while accommodating Chinese titles;
      // wide description columns cap around 240px so they wrap cleanly.
      final minW = c == 0 ? 78.0 : 100.0;
      final maxW = c == 0 && colCount >= 2 ? 156.0 : 250.0;
      widths[c] = w.clamp(minW, maxW);
    }
    return widths;
  }

  Map<int, TableColumnWidth> _computeFlexColumnWidths({
    required List<double> naturalWidths,
    required double maxW,
  }) {
    final colCount = naturalWidths.length;
    if (colCount == 2) {
      // Cap the first column at most 36% of card width so descriptions get >= 64%.
      final rawRatio =
          naturalWidths[0] / max(1.0, naturalWidths[0] + naturalWidths[1]);
      final firstFrac = rawRatio.clamp(0.20, 0.36);
      return {
        0: FixedColumnWidth((maxW * firstFrac).roundToDouble()),
        1: const FlexColumnWidth(1),
      };
    }
    return {
      for (var c = 0; c < colCount; c++) c: FlexColumnWidth(naturalWidths[c]),
    };
  }

  Widget _buildResponsiveTable({
    required List<String> headers,
    required List<List<String>> rows,
    required Map<int, TableColumnWidth> columnWidths,
  }) {
    return Table(
      columnWidths: columnWidths,
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: const TableBorder(
        horizontalInside: BorderSide(
          color: Color.fromRGBO(0, 0, 0, 0.05),
          width: 0.8,
        ),
        verticalInside: BorderSide(
          color: Color.fromRGBO(0, 0, 0, 0.04),
          width: 0.6,
        ),
      ),
      children: [
        TableRow(
          decoration: const BoxDecoration(
            color: Color(0xFFF7F7FA),
            border: Border(
              bottom: BorderSide(color: CangjieColors.line, width: 1),
            ),
          ),
          children: [
            for (var c = 0; c < headers.length; c++)
              _cellBox(headers[c], isHeader: true, isFirstCol: c == 0),
          ],
        ),
        for (var rIdx = 0; rIdx < rows.length; rIdx++)
          TableRow(
            decoration: BoxDecoration(
              color: rIdx.isOdd
                  ? const Color(0xFFFDFDFE)
                  : CangjieColors.surface,
            ),
            children: [
              for (var c = 0; c < headers.length; c++)
                _cellBox(
                  c < rows[rIdx].length ? rows[rIdx][c] : '',
                  isFirstCol: c == 0,
                ),
            ],
          ),
      ],
    );
  }

  Widget _cellBox(
    String text, {
    bool isHeader = false,
    bool isFirstCol = false,
  }) {
    final baseStyle = TextStyle(
      fontSize: isHeader ? 12.2 : 13.0,
      fontWeight: isHeader ? FontWeight.w600 : FontWeight.w400,
      height: 1.48,
      color: isHeader
          ? CangjieColors.t2
          : (isFirstCol ? CangjieColors.t1 : const Color(0xFF26262E)),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: isHeader ? 9 : 10,
      ),
      child: Text.rich(
        TextSpan(
          style: baseStyle,
          children: _buildMarkdownSpans(text, baseStyle, onToast),
        ),
        softWrap: true,
      ),
    );
  }

  void _openFullscreen(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: CangjieColors.bg,
          appBar: AppBar(
            backgroundColor: CangjieColors.bg,
            foregroundColor: CangjieColors.t1,
            elevation: 0,
            title: Text(
              block.tableTitle ?? '表格详情',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            scrollDirection: Axis.horizontal,
            child: SingleChildScrollView(
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(Colors.white),
                dataRowColor: WidgetStateProperty.all(Colors.white),
                dataRowMaxHeight: double.infinity,
                columns: block.tableHeaders
                    .map(
                      (h) => DataColumn(
                        label: Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: CangjieColors.t1,
                            ),
                            children: _buildMarkdownSpans(
                              h,
                              const TextStyle(fontWeight: FontWeight.w600),
                              onToast,
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(),
                rows: block.tableRows
                    .map(
                      (r) => DataRow(
                        cells: [
                          for (var c = 0; c < block.tableHeaders.length; c++)
                            DataCell(
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 320),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: Text.rich(
                                    TextSpan(
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        height: 1.45,
                                        color: CangjieColors.t1,
                                      ),
                                      children: _buildMarkdownSpans(
                                        c < r.length ? r[c] : '',
                                        const TextStyle(fontSize: 13.5),
                                        onToast,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _BarIconBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      onTap: onTap,
      pressedScale: 0.88,
      child: SizedBox(
        width: 34,
        height: 34,
        child: Icon(icon, size: 15, color: const Color(0xFF8E8E99)),
      ),
    );
  }
}
