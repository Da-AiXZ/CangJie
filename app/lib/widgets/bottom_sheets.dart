import 'dart:math';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/cangjie_models.dart';
import '../services/cangjie_controller.dart';
import '../services/live_cangjie_gateway.dart';
import '../theme/cangjie_tokens.dart';
import 'cangjie_icons.dart';
import 'fold_box.dart';

/// 3-layer draggable bottom sheet (`models` / `config` / `settings`).
class CangjieBottomSheet extends StatefulWidget {
  final CangjieController controller;

  const CangjieBottomSheet({super.key, required this.controller});

  @override
  State<CangjieBottomSheet> createState() => _CangjieBottomSheetState();
}

class _CangjieBottomSheetState extends State<CangjieBottomSheet> {
  double _dragY = 0;
  bool _dragging = false;
  bool _prevOpen = false;
  bool _settledClosed = true;
  int _openEpoch = 0;

  @override
  void initState() {
    super.initState();
    _prevOpen = widget.controller.sheetOpen;
    _settledClosed = !_prevOpen;
    widget.controller.addListener(_syncOpenEpoch);
  }

  @override
  void didUpdateWidget(covariant CangjieBottomSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_syncOpenEpoch);
      _prevOpen = widget.controller.sheetOpen;
      _settledClosed = !_prevOpen;
      widget.controller.addListener(_syncOpenEpoch);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncOpenEpoch);
    super.dispose();
  }

  void _syncOpenEpoch() {
    final nowOpen = widget.controller.sheetOpen;
    if (!_prevOpen && nowOpen) {
      _openEpoch++;
      _settledClosed = false;
    } else if (nowOpen) {
      _settledClosed = false;
    }
    _prevOpen = nowOpen;
  }

  double _targetFraction(String page) {
    switch (page) {
      case 'config':
        return 0.68;
      case 'settings':
        return 0.88;
      default:
        return 0.72;
    }
  }

  String _pageTitle(String page) {
    switch (page) {
      case 'config':
        return '模型配置与路由';
      case 'settings':
        return '设置';
      default:
        return '选择模型';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    _syncOpenEpoch();
    final open = c.sheetOpen;
    final screenH = MediaQuery.sizeOf(context).height;
    final page = c.sheetPage;
    final isSecondaryBg = page == 'config' || page == 'settings';
    final sheetHeight = screenH * _targetFraction(page);

    return IgnorePointer(
      ignoring: !open,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: c.closeSheet,
              child: AnimatedOpacity(
                opacity: open ? (1 - (_dragY / 420)).clamp(0.0, 1.0) : 0.0,
                duration: Duration(milliseconds: _dragging ? 0 : 320),
                child: Container(
                  color: const Color.fromRGBO(14, 14, 18, 0.26),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedSlide(
              offset: open ? Offset.zero : const Offset(0, 1.05),
              duration: Duration(milliseconds: _dragging ? 0 : 480),
              curve: CangjieCurves.easeIos,
              onEnd: () {
                if (!widget.controller.sheetOpen && mounted && !_settledClosed) {
                  setState(() => _settledClosed = true);
                }
              },
              child: Transform.translate(
                offset: Offset(0, _dragY),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 460),
                  curve: CangjieCurves.easeIos,
                  height: sheetHeight,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: isSecondaryBg
                        ? CangjieColors.sheetSecondaryBg
                        : CangjieColors.surface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color.fromRGBO(20, 22, 30, 0.18),
                        blurRadius: 60,
                        offset: Offset(0, -18),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      // Grabber handle for drag-to-dismiss
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) =>
                            setState(() => _dragging = true),
                        onVerticalDragUpdate: (d) {
                          setState(() {
                            _dragY = max(0, _dragY + d.delta.dy);
                          });
                        },
                        onVerticalDragEnd: (_) {
                          if (_dragY > 96) {
                            setState(() {
                              _dragging = false;
                              _dragY = 0;
                            });
                            c.closeSheet();
                          } else {
                            setState(() {
                              _dragging = false;
                              _dragY = 0;
                            });
                          }
                        },
                        child: Container(
                          height: 22,
                          alignment: Alignment.center,
                          child: Container(
                            width: 36,
                            height: 5,
                            decoration: BoxDecoration(
                              color: const Color.fromRGBO(0, 0, 0, 0.13),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                      // Header
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 12, 4),
                        child: SizedBox(
                          height: 46,
                          child: Row(
                            children: [
                              if (c.sheetStack.length > 1)
                                SpringTap(
                                  onTap: c.popSheetPage,
                                  pressedScale: 0.90,
                                  child: const SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: Icon(
                                      Icons.chevron_left_rounded,
                                      size: 26,
                                      color: Color(0xFF2B2B33),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    left: c.sheetStack.length > 1 ? 2 : 10,
                                  ),
                                  child: Text(
                                    _pageTitle(page),
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: CangjieColors.t1,
                                    ),
                                  ),
                                ),
                              ),
                              if (page == 'models')
                                SpringTap(
                                  onTap: () => c.pushSheetPage('config'),
                                  pressedScale: 0.90,
                                  child: const SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: Icon(
                                      Icons.settings_outlined,
                                      size: 19,
                                      color: Color(0xFF3A3A44),
                                    ),
                                  ),
                                ),
                              SpringTap(
                                key: const Key('sheet_close_btn'),
                                onTap: c.closeSheet,
                                pressedScale: 0.90,
                                child: const SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: Color(0xFF3A3A44),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (page == 'config')
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                            child: Text(
                              '主对话模型：${c.routing.chatModel.trim().isEmpty ? "未配置模型" : c.routing.chatModel}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: CangjieColors.t3,
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: (!open && _settledClosed)
                            ? const SizedBox.shrink()
                            : AnimatedSwitcher(
                                key: ValueKey('sheet_epoch_$_openEpoch'),
                                duration: open
                                    ? const Duration(milliseconds: 240)
                                    : Duration.zero,
                                switchInCurve: CangjieCurves.ease,
                                child: _buildBody(page),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(String page) {
    switch (page) {
      case 'config':
        return _ConfigPage(
          key: const ValueKey('page_config'),
          controller: widget.controller,
        );
      case 'settings':
        return _SettingsPage(
          key: const ValueKey('page_settings'),
          controller: widget.controller,
        );
      default:
        return _ModelsPage(
          key: const ValueKey('page_models'),
          controller: widget.controller,
        );
    }
  }
}

class _ModelsPage extends StatelessWidget {
  final CangjieController controller;

  const _ModelsPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final connected = c.connectedProviders;
    final models = c.availableModelOptions;

    if (connected.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          28 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F7F9),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: CangjieColors.line),
            ),
            child: Column(
              children: [
                const CangjieIcon(
                  'model_empty',
                  size: 30,
                  color: Color(0xFF7A7A86),
                ),
                const SizedBox(height: 12),
                const Text(
                  '暂无可用模型',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: CangjieColors.t1,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '设置中尚未配置任何服务商的 API 密钥，模型列表已屏蔽未配置提供商与虚拟模型。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: CangjieColors.t2,
                  ),
                ),
                const SizedBox(height: 16),
                SpringTap(
                  onTap: () => c.pushSheetPage('settings'),
                  pressedScale: 0.97,
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: BoxDecoration(
                      color: CangjieColors.darkBtn,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      '去配置 API 密钥',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (models.isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Text(
              '以下服务商已填入密钥，但模型目录为空，请拉取或手动添加真实模型：',
              style: TextStyle(fontSize: 12.5, color: CangjieColors.t2),
            ),
          ),
          for (final prov in connected)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F7F9),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: CangjieColors.line),
              ),
              child: Row(
                children: [
                  CangjieIcon(
                    resolveProviderIconKey(
                      providerId: prov.id,
                      providerName: prov.name,
                      protocol: prov.protocol,
                      baseUrl: prov.baseUrl,
                    ),
                    size: 20,
                    color: const Color(0xFF14141A),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      prov.name,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => c.fetchModelsForProvider(prov.id),
                    child: const Text('拉取模型'),
                  ),
                  TextButton(
                    onPressed: () => c.pushSheetPage('settings'),
                    child: const Text('管理'),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (final m in models) _modelRow(m, c),
        const SizedBox(height: 6),
        SpringTap(
          onTap: () => c.pushSheetPage('settings'),
          pressedScale: 0.99,
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: const [
                  Icon(
                    Icons.tune_rounded,
                    size: 17,
                    color: CangjieColors.t3,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '管理已配置服务商与真实模型',
                      style: TextStyle(fontSize: 13, color: CangjieColors.t3),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 17,
                    color: CangjieColors.t3,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _modelRow(ModelOption m, CangjieController c) {
    final active = c.routing.chatModel == m.name;
    return SpringTap(
      onTap: () => c.selectChatModel(m.name),
      pressedScale: 0.99,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(13)),
        child: Row(
          children: [
            CangjieIcon(
              m.iconKey,
              size: 20,
              color: const Color(0xFF14141A),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                m.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: CangjieColors.t1,
                ),
              ),
            ),
            Text(
              m.ratio,
              style: const TextStyle(fontSize: 12, color: CangjieColors.t3),
            ),
            const SizedBox(width: 10),
            AnimatedOpacity(
              opacity: active ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              child: const Icon(
                Icons.check_rounded,
                size: 18,
                color: CangjieColors.acc,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfigPage extends StatelessWidget {
  final CangjieController controller;

  const _ConfigPage({super.key, required this.controller});

  void _pickOption(
    BuildContext context,
    String title,
    List<String> options,
    String current,
    ValueChanged<String> onSelect,
  ) {
    FocusManager.instance.primaryFocus?.unfocus();
    showModalBottomSheet(
      context: context,
      backgroundColor: CangjieColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ...options.map((v) {
                final sel = v == current;
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  leading: Icon(
                    Icons.check_rounded,
                    color: sel ? CangjieColors.acc : Colors.transparent,
                    size: 18,
                  ),
                  title: Text(
                    v,
                    style: TextStyle(
                      fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  onTap: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Navigator.pop(ctx);
                    onSelect(v);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        FocusManager.instance.primaryFocus?.unfocus();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final r = c.routing;
    final modelPool = c.allSelectableModelNames;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        2,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _groupCard([
          _cfgRow(
            '思考强度',
            r.thinkingIntensity,
            () => _pickOption(
              context,
              '思考强度',
              const ['关闭', '低', '高', '极致'],
              r.thinkingIntensity,
              c.updateThinkingIntensity,
            ),
          ),
          _sep(),
          _cfgRow(
            '上下文窗口',
            r.contextWindow,
            () => _pickOption(
              context,
              '上下文窗口',
              const ['300K', '600K', '1M'],
              r.contextWindow,
              c.updateContextWindow,
            ),
          ),
        ]),
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 18, 8, 7),
          child: Text(
            '双核按职责模型路由（dsh & PlotPilot 共用密钥池）',
            style: TextStyle(fontSize: 11.5, color: CangjieColors.t3),
          ),
        ),
        _groupCard([
          _cfgRow(
            '写章内核模型 (PlotPilot)',
            r.writerModel.trim().isEmpty ? '未配置模型' : r.writerModel,
            () {
              if (modelPool.isEmpty) {
                c.showToast('请先前往设置配置服务商 API 密钥');
                c.pushSheetPage('settings');
                return;
              }
              _pickOption(
                context,
                '写章内核模型',
                modelPool,
                r.writerModel,
                (v) => c.updateRoleRouting(writerModel: v),
              );
            },
          ),
          _sep(),
          _cfgRow(
            '辅助摘要 / 审毒模型',
            r.auxModel.trim().isEmpty ? '跟随对话模型（默认）' : r.auxModel,
            () {
              const inheritLabel = '跟随对话模型（默认）';
              _pickOption(
                context,
                '辅助摘要 / 审毒模型',
                [inheritLabel, ...modelPool],
                r.auxModel.trim().isEmpty ? inheritLabel : r.auxModel,
                (v) => c.updateRoleRouting(
                  auxModel: v == inheritLabel ? '' : v,
                ),
              );
            },
          ),
          _sep(),
          _cfgRow(
            '语义嵌入 (可选)',
            r.embeddingModel,
            () => _pickOption(
              context,
              '语义嵌入模式',
              const ['未启用（使用本地回退）', 'text-embedding-3-small', 'bge-m3'],
              r.embeddingModel,
              (v) => c.updateRoleRouting(embeddingModel: v),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        _groupCard([
          _switchRow(
            'lossless-claw 无损记忆 (LCM)',
            r.lcmEnabled,
            (v) => c.updateRoleRouting(lcmEnabled: v),
          ),
          _sep(),
          _switchRow(
            'PlotPilot 跨章前缀缓存优化',
            r.plotPilotCrossChapterCache,
            (v) => c.updateRoleRouting(crossChapterCache: v),
          ),
        ]),
        const Padding(
          padding: EdgeInsets.fromLTRB(6, 12, 6, 0),
          child: Text(
            '思考强度决定前台 AI 在回答前推演多久；长篇建议上下文保持 600K 以上。审毒子代理默认跟随当前对话模型，也可按需单独指定。',
            style: TextStyle(
              fontSize: 12,
              height: 1.65,
              color: CangjieColors.t3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _groupCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.lineSoft),
        boxShadow: CangjieShadows.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _sep() => Container(
        height: 1,
        margin: const EdgeInsets.symmetric(horizontal: 16),
        color: const Color.fromRGBO(0, 0, 0, 0.055),
      );

  Widget _cfgRow(String label, String value, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 15, color: CangjieColors.t1),
              ),
            ),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, color: CangjieColors.t3),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: Color(0xFFC0C0CA),
            ),
          ],
        ),
      ),
    );
  }

  Widget _switchRow(String label, bool val, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 14.5, color: CangjieColors.t1),
            ),
          ),
          Switch.adaptive(
            value: val,
            activeTrackColor: CangjieColors.acc,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _SettingsPage extends StatefulWidget {
  final CangjieController controller;

  const _SettingsPage({super.key, required this.controller});

  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage> {
  final Map<String, bool> _showKey = {};
  final Set<String> _fetching = {};
  bool _addFormOpen = false;
  int _addTabIndex = 0; // 0: 第三方提供商, 1: 自定义 API
  String _selectedPresetProvider = 'anthropic';

  final TextEditingController _presetKeyCtrl = TextEditingController();
  final TextEditingController _presetUrlCtrl = TextEditingController();
  final TextEditingController _customIdCtrl = TextEditingController();
  final TextEditingController _customNameCtrl = TextEditingController();
  final TextEditingController _customUrlCtrl = TextEditingController();
  final TextEditingController _customKeyCtrl = TextEditingController();

  @override
  void dispose() {
    _presetKeyCtrl.dispose();
    _presetUrlCtrl.dispose();
    _customIdCtrl.dispose();
    _customNameCtrl.dispose();
    _customUrlCtrl.dispose();
    _customKeyCtrl.dispose();
    super.dispose();
  }

  String _presetDisplayName(String id) {
    switch (id) {
      case 'anthropic':
        return 'Anthropic';
      case 'deepseek':
        return 'DeepSeek';
      case 'google':
        return 'Google Gemini';
      case 'kimi':
        return 'Kimi (Moonshot)';
      case 'qwen':
        return 'Qwen (通义千问)';
      case 'glm':
        return 'GLM (智谱)';
      case 'minimax':
        return 'MiniMax';
      case 'stepfun':
        return 'StepFun (阶跃星辰)';
      case 'xiaomi':
        return 'Xiaomi MiMo';
      case 'hunyuan':
        return '腾讯混元';
      case 'openai':
        return 'OpenAI';
      case 'volcengine':
        return 'Volcengine (豆包)';
      case 'xai':
        return 'xAI (Grok)';
      case 'openrouter':
        return 'OpenRouter';
      default:
        return id.toUpperCase();
    }
  }

  void _saveNewProvider() {
    final c = widget.controller;
    if (_addTabIndex == 0) {
      final rawUrl = _presetUrlCtrl.text.trim();
      final effectiveUrl = rawUrl.isNotEmpty
          ? rawUrl
          : LiveCangjieGateway.defaultBaseUrlForProvider(_selectedPresetProvider);
      final proto = _selectedPresetProvider == 'anthropic'
          ? 'anthropic'
          : _selectedPresetProvider == 'google'
              ? 'google'
              : _selectedPresetProvider == 'deepseek'
                  ? 'deepseek'
                  : 'openai';
      c.addCustomProvider(
        ProviderConfig(
          id: _selectedPresetProvider,
          name: _presetDisplayName(_selectedPresetProvider),
          protocol: proto,
          apiKey: _presetKeyCtrl.text.trim(),
          baseUrl: effectiveUrl,
        ),
      );
      _presetKeyCtrl.clear();
      _presetUrlCtrl.clear();
    } else {
      final id = _customIdCtrl.text.trim().isEmpty
          ? 'custom_${DateTime.now().millisecondsSinceEpoch}'
          : _customIdCtrl.text.trim();
      final name = _customNameCtrl.text.trim().isEmpty
          ? id
          : _customNameCtrl.text.trim();
      c.addCustomProvider(
        ProviderConfig(
          id: id,
          name: name,
          protocol: 'openai',
          apiKey: _customKeyCtrl.text.trim(),
          baseUrl: _customUrlCtrl.text.trim(),
        ),
      );
      _customIdCtrl.clear();
      _customNameCtrl.clear();
      _customUrlCtrl.clear();
      _customKeyCtrl.clear();
    }
    setState(() => _addFormOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        2,
        16,
        26 +
            MediaQuery.paddingOf(context).bottom +
            MediaQuery.viewInsetsOf(context).bottom,
      ),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 2, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '模型',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 6),
              Text(
                '填入各提供商的 API 密钥即可同步下发至 dsh 与 PlotPilot。密钥只保存在本机。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.62,
                  color: CangjieColors.t2,
                ),
              ),
            ],
          ),
        ),
        for (final prov in c.providers) _buildProviderCard(prov),
        if (c.liveGateway != null) _buildRuntimeStatusCard(context, c),
        const SizedBox(height: 4),
        SpringTap(
          onTap: () => setState(() => _addFormOpen = !_addFormOpen),
          pressedScale: 0.985,
          child: Container(
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color.fromRGBO(0, 0, 0, 0.16),
              ),
            ),
            alignment: Alignment.center,
            child: const Text(
              '＋ 添加模型提供商',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFF3A3A44),
              ),
            ),
          ),
        ),
        SmoothFold(
          open: _addFormOpen,
          child: _buildAddProviderForm(),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Center(
            child: Text(
              '仓颉 · 1.0.0 · ${c.runtimeStatus.launchMode == 'tawcroot' ? 'tawcroot' : 'PRoot'} 本地双引擎',
              style: const TextStyle(fontSize: 10.5, color: Color(0xFFB4B4BF)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRuntimeStatusCard(BuildContext context, CangjieController c) {
    final st = c.runtimeStatus;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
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
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: st.ready
                      ? CangjieColors.acc
                      : st.phase == 'error'
                          ? const Color(0xFFD9534F)
                          : const Color(0xFFE0A030),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${st.launchMode == 'tawcroot' ? 'tawcroot' : 'PRoot'} 本地双核状态',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                st.ready ? '已就绪' : st.phase,
                style: TextStyle(
                  fontSize: 11.5,
                  color: st.ready ? CangjieColors.accText : CangjieColors.t3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            st.ready
                ? 'PlotPilot (:8005): 在线  ·  dsh (:3080): 在线'
                : 'PlotPilot (:8005): ${st.plotpilotReady ? "在线" : "启动中"}  ·  dsh (:3080): ${st.dshReady ? "在线" : "启动中"}\n${st.message}',
            style: const TextStyle(fontSize: 11.5, height: 1.5, color: CangjieColors.t2),
          ),
          if (c.batteryOptimizationIgnored == false) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E8),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF0D79E)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '未豁免电池优化，息屏可能中断后台引擎',
                      style: TextStyle(fontSize: 11, color: Color(0xFF8A5E14)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: c.requestIgnoreBatteryOptimizations,
                    child: const Text(
                      '去豁免',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF8A5E14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    await c.refreshRuntimeLogs();
                    if (!context.mounted) return;
                    final logText = c.runtimeLogs.isEmpty
                        ? ''
                        : c.runtimeLogs.reversed.take(120).toList().reversed.join('\n');
                    showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(
                          '${st.launchMode == 'tawcroot' ? 'tawcroot' : 'PRoot'} 运行日志',
                        ),
                        content: SizedBox(
                          width: double.maxFinite,
                          height: 320,
                          child: SingleChildScrollView(
                            child: SelectableText(
                              logText.isEmpty ? '暂无日志' : logText,
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                            ),
                          ),
                        ),
                        actions: [
                          if (logText.isNotEmpty)
                            TextButton(
                              onPressed: () async {
                                await Clipboard.setData(ClipboardData(text: logText));
                                c.showToast('已复制运行日志');
                              },
                              child: const Text('复制'),
                            ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    );
                  },
                  child: const Text('日志', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: c.restartLocalRuntime,
                  child: const Text('重启', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: c.stopLocalRuntime,
                  child: const Text('停止', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProviderCard(ProviderConfig prov) {
    final c = widget.controller;
    final keyVisible = _showKey[prov.id] ?? false;
    final busy = _fetching.contains(prov.id);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.line),
        boxShadow: CangjieShadows.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => c.toggleProviderExpanded(prov.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFF101014),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: CangjieIcon(
                      resolveProviderIconKey(
                        providerId: prov.id,
                        providerName: prov.name,
                        protocol: prov.protocol,
                        baseUrl: prov.baseUrl,
                      ),
                      size: 20,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          prov.name,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          prov.isConnected
                              ? '已连接 · ${prov.models.length} 个模型'
                              : '未配置密钥',
                          style: const TextStyle(
                            fontSize: 11,
                            color: CangjieColors.t3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: prov.isConnected
                          ? CangjieColors.acc
                          : const Color.fromRGBO(0, 0, 0, 0.12),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: prov.expanded ? 0.25 : 0.0,
                    duration: const Duration(milliseconds: 340),
                    curve: CangjieCurves.ease,
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: Color(0xFFC2C2CC),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SmoothFold(
            open: prov.expanded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 2, 13, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _inputBox(
                    label: 'API 密钥',
                    initialValue: prov.apiKey,
                    hint: 'sk-...',
                    obscure: !keyVisible,
                    onChanged: (v) =>
                        c.updateProviderField(prov.id, apiKey: v),
                    trailing: IconButton(
                      icon: Icon(
                        keyVisible
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 17,
                        color: const Color(0xFF8A8A95),
                      ),
                      onPressed: () =>
                          setState(() => _showKey[prov.id] = !keyVisible),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _inputBox(
                    label: 'API 地址',
                    initialValue: prov.baseUrl,
                    hint: '提供商默认',
                    onChanged: (v) =>
                        c.updateProviderField(prov.id, baseUrl: v),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '模型目录 (${prov.models.length} 个)',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF6F6F7A),
                        ),
                      ),
                      GestureDetector(
                        onTap: busy
                            ? null
                            : () async {
                                setState(() => _fetching.add(prov.id));
                                await c.fetchModelsForProvider(prov.id);
                                if (mounted) {
                                  setState(() => _fetching.remove(prov.id));
                                }
                              },
                        child: Text(
                          busy ? '获取中…' : '获取可用模型',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF55606F),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (var idx = 0; idx < prov.models.length; idx++)
                    _buildModelSpecRow(prov, idx),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: () => c.addModelToProvider(prov.id),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF4C4C57),
                        side: const BorderSide(
                          color: Color.fromRGBO(0, 0, 0, 0.16),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        '＋ 添加模型',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModelSpecRow(ProviderConfig prov, int idx) {
    final m = prov.models[idx];
    return Container(
      key: ObjectKey(m),
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFBFBFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: CangjieColors.line),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: m.id,
                  onChanged: (v) => widget.controller
                      .updateProviderModel(prov.id, idx, id: v),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    border: InputBorder.none,
                    hintText: '模型 ID',
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                onPressed: () => setState(() => m.expanded = !m.expanded),
              ),
              IconButton(
                icon: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: Color(0xFFA0A0AB),
                ),
                onPressed: () =>
                    widget.controller.removeModelFromProvider(prov.id, idx),
              ),
            ],
          ),
          SmoothFold(
            open: m.expanded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: _inputBox(
                      label: '上下文窗口',
                      initialValue: m.contextWindow,
                      onChanged: (v) => widget.controller
                          .updateProviderModel(prov.id, idx, contextWindow: v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _inputBox(
                      label: '最大输出',
                      initialValue: m.maxOutput,
                      onChanged: (v) => widget.controller
                          .updateProviderModel(prov.id, idx, maxOutput: v),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddProviderForm() {
    const presets = [
      'anthropic',
      'deepseek',
      'google',
      'kimi',
      'qwen',
      'glm',
      'minimax',
      'stepfun',
      'xiaomi',
      'hunyuan',
      'openai',
      'volcengine',
      'xai',
      'openrouter',
    ];
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: CangjieColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CangjieColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: CangjieColors.fill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                _tabBtn('第三方提供商', 0),
                _tabBtn('自定义 API', 1),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_addTabIndex == 0) ...[
            const Text(
              '提供商',
              style: TextStyle(fontSize: 11, color: Color(0xFF6F6F7A)),
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              initialValue: _selectedPresetProvider,
              decoration: InputDecoration(
                filled: true,
                fillColor: CangjieColors.inputSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                isDense: true,
              ),
              items: presets
                  .map(
                    (p) => DropdownMenuItem(
                      value: p,
                      child: Row(
                        children: [
                          CangjieIcon(
                            resolveProviderIconKey(providerId: p),
                            size: 16,
                            color: const Color(0xFF14141A),
                          ),
                          const SizedBox(width: 8),
                          Text(_presetDisplayName(p)),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedPresetProvider = v);
              },
            ),
            const SizedBox(height: 10),
            _ctrlBox('API 密钥', _presetKeyCtrl, '输入 API 密钥', obscure: true),
            const SizedBox(height: 10),
            _ctrlBox('API 地址 (可选)', _presetUrlCtrl, '提供商默认'),
          ] else ...[
            _ctrlBox('Provider ID', _customIdCtrl, 'acme-gateway'),
            const SizedBox(height: 10),
            _ctrlBox('显示名称', _customNameCtrl, '自定义中转站'),
            const SizedBox(height: 10),
            _ctrlBox('API 地址', _customUrlCtrl, 'https://gateway.example/v1'),
            const SizedBox(height: 10),
            _ctrlBox('API 密钥', _customKeyCtrl, '输入 API 密钥', obscure: true),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SpringTap(
                  onTap: () => setState(() => _addFormOpen = false),
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2F2F4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: const Text('取消'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SpringTap(
                  onTap: _saveNewProvider,
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: CangjieColors.darkBtn,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      '保存',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tabBtn(String title, int index) {
    final active = _addTabIndex == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _addTabIndex = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          height: 36,
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: active ? CangjieShadows.card : null,
          ),
          alignment: Alignment.center,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? CangjieColors.t1 : CangjieColors.t2,
            ),
          ),
        ),
      ),
    );
  }

  Widget _inputBox({
    required String label,
    required String initialValue,
    String hint = '',
    bool obscure = false,
    ValueChanged<String>? onChanged,
    Widget? trailing,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Color(0xFF6F6F7A)),
        ),
        const SizedBox(height: 5),
        Container(
          height: 44,
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(
            color: CangjieColors.inputSurface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: initialValue,
                  obscureText: obscure,
                  onChanged: onChanged,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: hint,
                    hintStyle: const TextStyle(color: Color(0xFFB4B4BE)),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ],
    );
  }

  Widget _ctrlBox(
    String label,
    TextEditingController ctrl,
    String hint, {
    bool obscure = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Color(0xFF6F6F7A)),
        ),
        const SizedBox(height: 5),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: CangjieColors.inputSurface,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: TextField(
            controller: ctrl,
            obscureText: obscure,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: hint,
              hintStyle: const TextStyle(color: Color(0xFFB4B4BE)),
            ),
          ),
        ),
      ],
    );
  }
}
