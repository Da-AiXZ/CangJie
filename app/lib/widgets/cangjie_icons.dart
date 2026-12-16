import 'dart:math' as math;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Resolve the canonical monochrome icon key for a real model or provider.
String resolveProviderIconKey({
  String? providerId,
  String? providerName,
  String? protocol,
  String? baseUrl,
  String? modelId,
}) {
  final m = (modelId ?? '').trim().toLowerCase();
  final p = '${providerId ?? ''} ${providerName ?? ''} ${baseUrl ?? ''}'
      .trim()
      .toLowerCase();
  final proto = (protocol ?? '').trim().toLowerCase();

  // Match model family first so relays (OpenRouter / OneAPI / custom) still
  // display each underlying model's true provider mark.
  if (m.contains('deepseek')) return 'deepseek';
  if (m.contains('claude')) return 'claude';
  if (m.contains('anthropic')) return 'anthropic';
  if (m.startsWith('gpt') ||
      m.startsWith('o1') ||
      m.startsWith('o3') ||
      m.startsWith('o4') ||
      m.contains('chatgpt') ||
      m.contains('openai')) {
    return 'openai';
  }
  if (m.contains('gemini') || m.contains('gemma')) return 'gemini';
  if (m.contains('qwen') || m.contains('qwq') || m.contains('tongyi')) {
    return 'qwen';
  }
  if (m.contains('kimi') || m.contains('moonshot')) return 'kimi';
  if (m.contains('glm') ||
      m.contains('chatglm') ||
      m.contains('zhipu') ||
      m.contains('zai')) {
    return 'glm';
  }
  if (m.contains('minimax') || m.contains('abab')) return 'minimax';
  if (m.contains('step')) return 'stepfun';
  if (m.contains('mimo') || m.contains('xiaomi')) return 'xiaomimimo';
  if (m.contains('doubao') || m.contains('seed-') || m.startsWith('ep-')) {
    return 'doubao';
  }
  if (m.contains('hunyuan')) return 'hunyuan';
  if (m.contains('grok')) return 'grok';
  if (m.contains('xai')) return 'xai';
  if (m.contains('mistral') || m.contains('mixtral') || m.contains('codestral')) {
    return 'mistral';
  }

  // Fallback to provider identity / endpoint / protocol.
  if (p.contains('deepseek')) return 'deepseek';
  if (p.contains('claude')) return 'claude';
  if (p.contains('anthropic') || proto == 'anthropic') return 'anthropic';
  if (p.contains('openai')) return 'openai';
  if (p.contains('gemini')) return 'gemini';
  if (p.contains('google') ||
      p.contains('generativelanguage') ||
      proto == 'google') {
    return 'google';
  }
  if (p.contains('qwen') ||
      p.contains('dashscope') ||
      p.contains('aliyuncs') ||
      p.contains('tongyi')) {
    return 'qwen';
  }
  if (p.contains('kimi') || p.contains('moonshot')) return 'kimi';
  if (p.contains('glm') ||
      p.contains('zhipu') ||
      p.contains('bigmodel') ||
      p.contains('zai')) {
    return 'glm';
  }
  if (p.contains('minimax')) return 'minimax';
  if (p.contains('stepfun') || p.contains('step-')) return 'stepfun';
  if (p.contains('xiaomi') || p.contains('mimo')) return 'xiaomimimo';
  if (p.contains('doubao')) return 'doubao';
  if (p.contains('volc') || p.contains('bytedance')) return 'volcengine';
  if (p.contains('hunyuan') || p.contains('tencent')) return 'hunyuan';
  if (p.contains('grok')) return 'grok';
  if (p.contains('xai') || p.contains('x.ai')) return 'xai';
  if (p.contains('openrouter')) return 'openrouter';
  if (p.contains('mistral')) return 'mistral';

  return 'provider_generic';
}

const Map<String, String> _brandLogoAssets = {
  'deepseek': 'assets/logos/deepseek.svg',
  'openai': 'assets/logos/openai.svg',
  'anthropic': 'assets/logos/anthropic.svg',
  'claude': 'assets/logos/claude.svg',
  'google': 'assets/logos/google.svg',
  'gemini': 'assets/logos/gemini.svg',
  'kimi': 'assets/logos/kimi.svg',
  'moonshot': 'assets/logos/moonshot.svg',
  'glm': 'assets/logos/zai.svg',
  'zai': 'assets/logos/zai.svg',
  'zhipu': 'assets/logos/zhipu.svg',
  'chatglm': 'assets/logos/chatglm.svg',
  'qwen': 'assets/logos/qwen.svg',
  'minimax': 'assets/logos/minimax.svg',
  'stepfun': 'assets/logos/stepfun.svg',
  'xiaomimimo': 'assets/logos/xiaomimimo.svg',
  'xiaomi': 'assets/logos/xiaomimimo.svg',
  'volcengine': 'assets/logos/volcengine.svg',
  'doubao': 'assets/logos/doubao.svg',
  'hunyuan': 'assets/logos/hunyuan.svg',
  'xai': 'assets/logos/xai.svg',
  'grok': 'assets/logos/grok.svg',
  'openrouter': 'assets/logos/openrouter.svg',
  'mistral': 'assets/logos/mistral.svg',
};

/// Custom UI chrome icons and official monochrome SVG provider brand marks.
class CangjieIcon extends StatelessWidget {
  final String name;
  final double size;
  final Color color;

  const CangjieIcon(
    this.name, {
    super.key,
    this.size = 20,
    this.color = const Color(0xFF14141A),
  });

  @override
  Widget build(BuildContext context) {
    final assetPath = _brandLogoAssets[name];
    if (assetPath != null) {
      // Kimi's official brand badge in light UI lists is a dark rounded tile
      // containing the white K + glint mark; avoid double-boxing on dark tiles.
      if (name == 'kimi' && color.computeLuminance() < 0.5) {
        return Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.16),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          child: SvgPicture.asset(
            assetPath,
            colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
          ),
        );
      }
      return SvgPicture.asset(
        assetPath,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
    }

    return CustomPaint(
      size: Size.square(size),
      painter: _CangjieIconPainter(name: name, color: color),
    );
  }
}

class _CangjieIconPainter extends CustomPainter {
  final String name;
  final Color color;

  const _CangjieIconPainter({required this.name, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.9;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (name) {
      case 'menu_left':
        stroke.strokeWidth = 2.4;
        canvas.drawLine(const Offset(2.8, 7.2), const Offset(21.2, 7.2), stroke);
        canvas.drawLine(const Offset(2.8, 18.0), const Offset(12.8, 18.0), stroke);
        break;
      case 'new_chat':
        final p = Path()
          ..moveTo(20.2, 11.6)
          ..cubicTo(20.2, 15.8, 16.5, 19.2, 12.0, 19.2)
          ..cubicTo(11.0, 19.2, 10.0, 19.04, 9.1, 18.74)
          ..lineTo(4.0, 20.4)
          ..lineTo(5.3, 16.8)
          ..cubicTo(4.3, 15.3, 3.8, 13.5, 3.8, 11.6)
          ..cubicTo(3.8, 7.4, 7.5, 4.0, 12.0, 4.0)
          ..cubicTo(16.5, 4.0, 20.2, 7.4, 20.2, 11.6)
          ..close();
        canvas.drawPath(p, stroke);
        canvas.drawLine(const Offset(12, 8.6), const Offset(12, 14.6), stroke);
        canvas.drawLine(const Offset(9, 11.6), const Offset(15, 11.6), stroke);
        break;
      case 'dots_h':
        canvas.drawCircle(const Offset(4.8, 12), 2.0, fill);
        canvas.drawCircle(const Offset(12.0, 12), 2.0, fill);
        canvas.drawCircle(const Offset(19.2, 12), 2.0, fill);
        break;
      case 'think_sparkle':
        final star = Path()
          ..moveTo(12, 2.4)
          ..quadraticBezierTo(13.2, 9.4, 19.6, 10.0)
          ..quadraticBezierTo(13.2, 11.2, 12.0, 17.6)
          ..quadraticBezierTo(10.8, 11.2, 4.4, 10.0)
          ..quadraticBezierTo(10.8, 9.4, 12.0, 2.4)
          ..close();
        canvas.drawPath(star, fill);
        break;
      case 'voice_wave':
        canvas.drawCircle(const Offset(11, 12), 1.9, fill);
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(11, 12), radius: 5.5),
          -0.62,
          1.24,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(11, 12), radius: 9.4),
          -0.66,
          1.32,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(11, 12), radius: 4.5),
          2.5,
          1.28,
          false,
          stroke,
        );
        break;
      case 'send_up':
        stroke.strokeWidth = 2.1;
        canvas.drawLine(const Offset(12, 19.5), const Offset(12, 5.0), stroke);
        final arrow = Path()
          ..moveTo(5.5, 11.2)
          ..lineTo(12.0, 4.8)
          ..lineTo(18.5, 11.2);
        canvas.drawPath(arrow, stroke);
        break;
      case 'book_plus':
        stroke.strokeWidth = 1.8;
        final rect = RRect.fromRectAndCorners(
          const Rect.fromLTRB(5, 3, 19, 21),
          topLeft: const Radius.circular(1.8),
          bottomLeft: const Radius.circular(1.8),
        );
        canvas.drawRRect(rect, stroke);
        canvas.drawLine(const Offset(5, 18.2), const Offset(19, 18.2), stroke);
        canvas.drawLine(const Offset(12, 7), const Offset(12, 12), stroke);
        canvas.drawLine(const Offset(9.5, 9.5), const Offset(14.5, 9.5), stroke);
        break;
      case 'model_empty':
      case 'provider_generic':
      default:
        stroke.strokeWidth = 1.75;
        final hex = Path();
        for (var i = 0; i < 6; i++) {
          final a = -math.pi / 6 + i * math.pi / 3;
          final x = 12.0 + 8.4 * math.cos(a);
          final y = 12.0 + 8.4 * math.sin(a);
          if (i == 0) {
            hex.moveTo(x, y);
          } else {
            hex.lineTo(x, y);
          }
        }
        hex.close();
        canvas.drawPath(hex, stroke);
        canvas.drawCircle(const Offset(12, 12), 2.3, fill);
        break;
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CangjieIconPainter oldDelegate) =>
      oldDelegate.name != name || oldDelegate.color != color;
}
