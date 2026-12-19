import 'package:material_ui/material_ui.dart';
import '../../models/cangjie_models.dart';
import '../../services/cangjie_controller.dart';
import '../../theme/cangjie_tokens.dart';
import '../../widgets/fold_box.dart';

/// Shared scaffold for standalone deep pages opened from the Right Drawer.
class StandalonePageScaffold extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget body;
  final List<Widget>? actions;

  const StandalonePageScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.body,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CangjieColors.bg,
      appBar: AppBar(
        backgroundColor: CangjieColors.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.chevron_left_rounded,
              size: 28, color: CangjieColors.t1),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: CangjieColors.t1,
              ),
            ),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 11, color: CangjieColors.t3),
            ),
          ],
        ),
        actions: actions,
      ),
      body: body,
    );
  }
}

/// Reusable button that quotes a PlotPilot item back to the foreground chat AI.
Widget buildAssignAiButton({
  required BuildContext context,
  required CangjieController controller,
  required RefAttachment ref,
  required String prompt,
  String label = '引用并让对话 AI 调整',
}) {
  return SpringTap(
    onTap: () {
      if (controller.isSending) {
        controller.showToast('当前回复仍在生成中，请等待完成或先停止后再发送');
        return;
      }
      controller.addReference(ref, closeRight: true);
      Navigator.of(context).popUntil((route) => route.isFirst);
      controller.sendMessage(prompt);
    },
    pressedScale: 0.97,
    child: Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: CangjieColors.darkBtn,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    ),
  );
}
