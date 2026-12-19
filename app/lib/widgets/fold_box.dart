import 'package:material_ui/material_ui.dart';
import '../theme/cangjie_tokens.dart';

/// Tactile press-scale wrapper using the prototype's `--spring` curve.
class SpringTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final BorderRadius? borderRadius;

  const SpringTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.96,
    this.borderRadius,
  });

  @override
  State<SpringTap> createState() => _SpringTapState();
}

class _SpringTapState extends State<SpringTap> {
  bool _down = false;

  void _setDown(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap != null || widget.onLongPress != null
          ? (_) => _setDown(true)
          : null,
      onTapUp: (_) => _setDown(false),
      onTapCancel: () => _setDown(false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 180),
        curve: _down ? Curves.easeOut : CangjieCurves.spring,
        child: widget.child,
      ),
    );
  }
}

/// Smooth expand/collapse panel matching CSS `.fold` + `.fold-body` transitions.
class SmoothFold extends StatelessWidget {
  final bool open;
  final Widget child;
  final Duration duration;

  const SmoothFold({
    super.key,
    required this.open,
    required this.child,
    this.duration = const Duration(milliseconds: 440),
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: open ? 1.0 : 0.0,
        duration: duration,
        curve: CangjieCurves.ease,
        child: AnimatedOpacity(
          opacity: open ? 1.0 : 0.0,
          duration: Duration(milliseconds: open ? 320 : 200),
          curve: Curves.easeOut,
          child: AnimatedSlide(
            offset: open ? Offset.zero : const Offset(0, -0.04),
            duration: duration,
            curve: CangjieCurves.ease,
            child: IgnorePointer(
              ignoring: !open,
              child: ExcludeFocus(
                excluding: !open,
                child: ExcludeSemantics(
                  excluding: !open,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small pill badge matching `.state-chip`.
class StateChipBadge extends StatelessWidget {
  final String text;
  final Color bgColor;
  final Color textColor;

  const StateChipBadge({
    super.key,
    required this.text,
    this.bgColor = CangjieColors.fill,
    this.textColor = CangjieColors.t2,
  });

  factory StateChipBadge.warn(String text) => StateChipBadge(
        text: text,
        bgColor: CangjieColors.warnBg,
        textColor: CangjieColors.warnText,
      );

  factory StateChipBadge.done(String text) => StateChipBadge(
        text: text,
        bgColor: CangjieColors.accBg,
        textColor: CangjieColors.accText,
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: textColor,
        ),
      ),
    );
  }
}
