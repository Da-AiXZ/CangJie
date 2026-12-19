import 'dart:math';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import '../services/cangjie_controller.dart';
import '../theme/cangjie_tokens.dart';
import '../widgets/bottom_sheets.dart';
import '../widgets/chat_area.dart';
import '../widgets/composer_dock.dart';
import '../widgets/left_drawer.dart';
import '../widgets/right_drawer.dart';

/// Root shell implementing bidirectional drawer push-scale-blur choreography
/// from `仓颉UI原型.html`.
class HomeShell extends StatefulWidget {
  final CangjieController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _leftAnim;
  late final AnimationController _rightAnim;
  bool _leftTarget = false;
  bool _rightTarget = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _leftTarget = widget.controller.leftDrawerOpen;
    _rightTarget = widget.controller.rightDrawerOpen;
    _leftAnim = AnimationController(
      vsync: this,
      value: _leftTarget ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 520),
    );
    _rightAnim = AnimationController(
      vsync: this,
      value: _rightTarget ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 520),
    );
    widget.controller.addListener(_syncDrawerAnimations);
  }

  void _syncDrawerAnimations() {
    final c = widget.controller;
    if (c.leftDrawerOpen != _leftTarget) {
      _leftTarget = c.leftDrawerOpen;
      if (_leftTarget) {
        _leftAnim.animateTo(1.0, curve: CangjieCurves.easeIos);
      } else {
        // Use animateBack so AnimationController finishes in dismissed (0.0) state
        // instead of animateTo(0.0) leaving status == completed.
        _leftAnim.animateBack(0.0, curve: CangjieCurves.easeIos);
      }
    }

    if (c.rightDrawerOpen != _rightTarget) {
      _rightTarget = c.rightDrawerOpen;
      if (_rightTarget) {
        _rightAnim.animateTo(1.0, curve: CangjieCurves.easeIos);
      } else {
        _rightAnim.animateBack(0.0, curve: CangjieCurves.easeIos);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_syncDrawerAnimations);
    _leftAnim.dispose();
    _rightAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenW = constraints.maxWidth;
        final leftWidth = screenW * 0.78;
        final rightWidth = screenW * 0.88;

        return Scaffold(
          backgroundColor: CangjieColors.bg,
          resizeToAvoidBottomInset: false,
          body: AnimatedBuilder(
            animation: Listenable.merge([c, _leftAnim, _rightAnim]),
            builder: (context, _) {
              final hasOverlay = c.novelModalOpen ||
                  c.sheetOpen ||
                  c.attachMenuOpen ||
                  c.leftDrawerOpen ||
                  c.rightDrawerOpen;
              final lp = _leftAnim.value;
              final rp = _rightAnim.value;
              final activeP = max(lp, rp);

              // Prototype `.app.pushed` / `.app.pushed-left` choreography:
              // scale -> 0.972, translateX -> ±20px, radius -> 26px, 5% dim overlay
              final appScale = lerpDouble(1.0, 0.972, activeP)!;
              final appDx = lp * 20.0 - rp * 20.0;
              final appRadius = 26.0 * activeP;

              return PopScope(
                canPop: !hasOverlay,
                onPopInvokedWithResult: (didPop, _) {
                  if (didPop) return;
                  if (c.novelModalOpen) {
                    c.closeNovelModal();
                  } else if (c.sheetOpen) {
                    if (c.sheetStack.length > 1) {
                      c.popSheetPage();
                    } else {
                      c.closeSheet();
                    }
                  } else if (c.attachMenuOpen) {
                    c.closeAttachMenu();
                  } else if (c.leftDrawerOpen || c.rightDrawerOpen) {
                    c.closeDrawers();
                  }
                },
                child: Stack(
              children: [
                // Main chat canvas
                Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..translateByDouble(appDx, 0.0, 0.0, 1.0)
                    ..scaleByDouble(appScale, appScale, 1.0, 1.0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(appRadius),
                    child: Stack(
                      children: [
                        Container(
                          color: CangjieColors.bg,
                          child: Stack(
                            children: [
                              ChatArea(controller: c),
                              Positioned.fill(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                                  ),
                                  child: ComposerDock(controller: c),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (activeP > 0.01)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Container(
                                color: const Color(0xFF0B0B0E)
                                    .withValues(alpha: 0.05 * activeP),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // Edge gesture strips to swipe drawers open smoothly
                if (activeP < 0.02 && !c.sheetOpen) ...[
                  Positioned(
                    left: 0,
                    top: 120,
                    bottom: 180,
                    width: 18,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd: (d) {
                        if ((d.primaryVelocity ?? 0) > 180) {
                          c.openLeftDrawer();
                        }
                      },
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 120,
                    bottom: 180,
                    width: 18,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd: (d) {
                        if ((d.primaryVelocity ?? 0) < -180) {
                          c.openRightDrawer();
                        }
                      },
                    ),
                  ),
                ],

                // Frosted scrim when either drawer is open
                if (activeP > 0.001)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: c.closeDrawers,
                      onHorizontalDragEnd: (d) {
                        final vx = d.primaryVelocity ?? 0;
                        if (c.leftDrawerOpen && vx < -180) c.closeDrawers();
                        if (c.rightDrawerOpen && vx > 180) c.closeDrawers();
                      },
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: 7.0 * activeP,
                          sigmaY: 7.0 * activeP,
                        ),
                        child: Container(
                          color: const Color(0xFFF8F8FA)
                              .withValues(alpha: 0.50 * activeP),
                        ),
                      ),
                    ),
                  ),

                // Left Drawer (78%)
                if (lp > 0.001)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: -leftWidth * (1 - lp),
                    width: leftWidth,
                    child: GestureDetector(
                      onHorizontalDragEnd: (d) {
                        if ((d.primaryVelocity ?? 0) < -200) {
                          c.closeDrawers();
                        }
                      },
                      child: LeftDrawerPanel(controller: c),
                    ),
                  ),

                // Right Drawer (88%, Agent-centric PlotPilot)
                if (rp > 0.001)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: -rightWidth * (1 - rp),
                    width: rightWidth,
                    child: GestureDetector(
                      onHorizontalDragEnd: (d) {
                        if ((d.primaryVelocity ?? 0) > 200) {
                          c.closeDrawers();
                        }
                      },
                      child: RightDrawerPanel(controller: c),
                    ),
                  ),

                // 3-layer draggable bottom sheet (models / config / settings)
                CangjieBottomSheet(controller: c),

                // Create novel centered blur modal
                if (c.novelModalOpen)
                  Positioned.fill(child: CreateNovelModal(controller: c)),

                // Floating dark glass toast
                if (c.toastMessage != null)
                  Positioned(
                    left: 32,
                    right: 32,
                    bottom: 132 + MediaQuery.paddingOf(context).bottom,
                    child: IgnorePointer(
                      child: Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: const Color.fromRGBO(18, 18, 22, 0.90),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: Text(
                                c.toastMessage!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
              );
          },
        ),
      );
      },
    );
  }
}
