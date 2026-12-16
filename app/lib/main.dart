import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'screens/home_shell.dart';
import 'services/cangjie_controller.dart';
import 'theme/cangjie_tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const CangjieApp());
}

class CangjieApp extends StatefulWidget {
  const CangjieApp({super.key});

  @override
  State<CangjieApp> createState() => _CangjieAppState();
}

class _CangjieAppState extends State<CangjieApp> {
  late final CangjieController _controller;

  @override
  void initState() {
    super.initState();
    _controller = CangjieController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '仓颉 · 对话式小说 Agent',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: CangjieColors.bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: CangjieColors.acc,
          surface: CangjieColors.surface,
        ),
        fontFamilyFallback: const [
          'HarmonyOS Sans SC',
          'MiSans',
          'PingFang SC',
          'Noto Sans CJK SC',
          'sans-serif',
        ],
      ),
      home: HomeShell(controller: _controller),
    );
  }
}
