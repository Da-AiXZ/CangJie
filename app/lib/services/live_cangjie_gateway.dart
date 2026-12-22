import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../models/cangjie_models.dart';
import 'dsh_client.dart';
import 'plotpilot_client.dart';
import 'runtime_bridge.dart';

/// Live incremental events parsed from `dsh` WebSocket (`session/follow` + `$events`).
class DshTurnEvent {
  final String kind; // 'step_start' | 'thinking_start' | 'thinking' | 'tool_delta' | 'tool_start' | 'tool_done' | 'text' | 'ask' | 'done' | 'error'
  final String? text;
  final String? id;
  final String? toolName;
  final String? toolInput;
  final String? toolOutput;
  final String? eventId;
  final List<AskQuestionItem>? questions;
  final bool replace;

  const DshTurnEvent({
    required this.kind,
    this.text,
    this.id,
    this.toolName,
    this.toolInput,
    this.toolOutput,
    this.eventId,
    this.questions,
    this.replace = false,
  });
}

class LiveNovelSnapshot {
  final String? novelTitle;
  final List<ChapterItem> chapters;
  final List<CharacterProfile> characters;
  final List<WorldDimensionItem> worldDimensions;
  final List<StorylineBranch> storylines;
  final List<ForeshadowItem> foreshadows;
  final List<KnowledgeTriple> triples;
  final List<LogicBreakpointItem> breakpoints;
  final List<SnapshotRecord> snapshots;
  final String autopilotStatus;
  final bool needsReview;
  final String reviewSessionId;
  final String reviewInvocationStatus;
  final String reviewOperation;
  final int activeChapterNumber;
  final double plotPilotCacheHitRate;

  const LiveNovelSnapshot({
    this.novelTitle,
    this.chapters = const [],
    this.characters = const [],
    this.worldDimensions = const [],
    this.storylines = const [],
    this.foreshadows = const [],
    this.triples = const [],
    this.breakpoints = const [],
    this.snapshots = const [],
    this.autopilotStatus = 'idle',
    this.needsReview = false,
    this.reviewSessionId = '',
    this.reviewInvocationStatus = '',
    this.reviewOperation = '',
    this.activeChapterNumber = 1,
    this.plotPilotCacheHitRate = 0.0,
  });
}

class _PersistentFollow {
  final String sessionId;
  final Completer<void> snapshotReady = Completer<void>();
  StreamSubscription<Map<String, dynamic>>? sub;
  void Function(Map<String, dynamic> frame)? onFrame;
  bool closed = false;

  _PersistentFollow(this.sessionId);

  void close() {
    closed = true;
    onFrame = null;
    if (!snapshotReady.isCompleted) {
      snapshotReady.complete();
    }
    sub?.cancel();
    sub = null;
  }
}

/// Real on-device Android PRoot gateway driving `dsh` (:3080) & `PlotPilot` (:8005).
class LiveCangjieGateway {
  final RuntimeBridge runtime;
  final DshClient dsh;
  final PlotPilotClient plotpilot;

  final Map<String, String> _sessionByConv = {};
  final Map<String, Future<String>> _creatingSessionByConv = {};
  final Map<String, int> _sessionEpochByConv = {};
  final Map<String, String> _selectedModelByConv = {};
  final Map<String, Future<void>> _selectingModelByConv = {};
  final Map<String, _PersistentFollow> _followsBySession = {};
  final Set<String> _ensuredWorkspaces = {};
  bool _eventsSubscribed = false;
  bool _hasSyncedDshSettings = false;
  String? _connectedDshToken;
  Future<void>? _inFlightSync;
  bool _syncDirty = false;
  ({
    List<ProviderConfig> providers,
    RoleModelRouting routing,
    String? activeNovelId,
  })? _pendingSyncArgs;
  String? lastSyncError;
  StreamSubscription<Map<String, dynamic>>? _eventsSub;
  final Map<String, List<AskQuestionItem>> _pendingAskQuestions = {};
  final Set<String> _pendingApprovalEventIds = {};
  void Function(String convId, String sessionId)? onSessionBound;
  bool _disposed = false;

  final StreamController<({String eventId, List<AskQuestionItem> questions})>
      _askStream = StreamController.broadcast();
  final StreamController<String> _askCancelStream = StreamController.broadcast();

  LiveCangjieGateway({
    RuntimeBridge? runtime,
    DshClient? dsh,
    PlotPilotClient? plotpilot,
  })  : runtime = runtime ?? RuntimeBridge(),
        dsh = dsh ?? DshClient(),
        plotpilot = plotpilot ?? PlotPilotClient();

  Stream<({String eventId, List<AskQuestionItem> questions})> get incomingAsks =>
      _askStream.stream;
  Stream<String> get incomingAskCancels => _askCancelStream.stream;

  void dispose() {
    _disposed = true;
    for (final follow in _followsBySession.values) {
      follow.close();
    }
    _followsBySession.clear();
    _eventsSub?.cancel();
    if (!_askStream.isClosed) _askStream.close();
    if (!_askCancelStream.isClosed) _askCancelStream.close();
    dsh.dispose();
    plotpilot.dispose();
  }

  /// Close any cached persistent follow stream for [convId].
  void releaseConversationSession(String convId) {
    _sessionEpochByConv[convId] = (_sessionEpochByConv[convId] ?? 0) + 1;
    final sid = _sessionByConv.remove(convId);
    _selectedModelByConv.remove(convId);
    if (sid != null) {
      _followsBySession.remove(sid)?.close();
    }
  }

  /// Hydrate persisted `convId -> dshSessionId` mappings loaded from disk.
  void seedConversationSessions(Map<String, String> convToSession) {
    for (final entry in convToSession.entries) {
      final sid = entry.value.trim();
      if (entry.key.isNotEmpty && sid.isNotEmpty && !_sessionByConv.containsKey(entry.key)) {
        _sessionByConv[entry.key] = sid;
      }
    }
  }

  /// Verify persisted `convId -> dshSessionId` bindings against host `session/list`.
  /// Returns any conversation IDs whose stale host session was evicted.
  Future<List<String>> reconcileKnownSessions() async {
    if (_sessionByConv.isEmpty) return const [];
    try {
      final items = await dsh.listSessions();
      final liveIds = items
          .map((m) => m['sessionId']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
      final evicted = <String>[];
      for (final entry in _sessionByConv.entries.toList()) {
        if (!liveIds.contains(entry.value)) {
          releaseConversationSession(entry.key);
          evicted.add(entry.key);
        }
      }
      return evicted;
    } catch (_) {
      return const [];
    }
  }

  Future<RuntimeStatus> ensureStarted() => runtime.ensureStarted();
  Future<RuntimeStatus> getRuntimeStatus() => runtime.getStatus();
  Future<List<String>> getRuntimeLogs() => runtime.getLogs();
  Future<void> restartRuntime() {
    _connectedDshToken = null;
    _hasSyncedDshSettings = false;
    for (final f in _followsBySession.values) {
      f.close();
    }
    _followsBySession.clear();
    dsh.resetConnection();
    return runtime.restartRuntime();
  }
  Future<void> stopRuntime() {
    _connectedDshToken = null;
    _hasSyncedDshSettings = false;
    for (final f in _followsBySession.values) {
      f.close();
    }
    _followsBySession.clear();
    dsh.resetConnection();
    return runtime.stopRuntime();
  }
  Future<void> deleteNovel(String novelId) => plotpilot.deleteNovel(novelId);
  Future<bool?> isIgnoringBatteryOptimizations() =>
      runtime.isIgnoringBatteryOptimizations();
  Future<bool> requestIgnoreBatteryOptimizations() =>
      runtime.requestIgnoreBatteryOptimizations();
  Future<String?> recognizeSpeech() => runtime.startSpeechRecognition();

  Future<bool> ensureDshConnected() async {
    if (dsh.isConnected && _connectedDshToken != null) {
      if (!_eventsSubscribed) {
        _eventsSubscribed = true;
        _eventsSub = dsh.muxMessages.listen(_handleMuxEvent);
      }
      return true;
    }
    final st = await runtime.getStatus();
    final token = st.dshToken;
    final hasLiveToken = st.dshReady && token != null && token.isNotEmpty;
    if (dsh.isConnected) {
      if (hasLiveToken && _connectedDshToken != null && _connectedDshToken != token) {
        for (final f in _followsBySession.values) {
          f.close();
        }
        _followsBySession.clear();
        dsh.resetConnection();
        _hasSyncedDshSettings = false;
        await dsh.connect(token);
        _connectedDshToken = token;
      } else if (hasLiveToken && _connectedDshToken == null) {
        _connectedDshToken = token;
      }
    } else {
      if (!hasLiveToken) return false;
      await dsh.connect(token);
      _connectedDshToken = token;
    }
    if (!_eventsSubscribed) {
      _eventsSubscribed = true;
      _eventsSub = dsh.muxMessages.listen(_handleMuxEvent);
    }
    return true;
  }

  void _handleMuxEvent(Map<String, dynamic> msg) {
    if (_disposed || msg['_stream'] != r'$events') return;
    final msgType = msg['type'];
    if (msgType == 'cancel') {
      final eventId = msg['eventId'] as String?;
      if (eventId != null) {
        _pendingAskQuestions.remove(eventId);
        _pendingApprovalEventIds.remove(eventId);
        if (!_askCancelStream.isClosed) _askCancelStream.add(eventId);
      }
      return;
    }
    if (msgType != 'waterfall') return;
    final evName = msg['event'] as String?;
    final eventId = msg['eventId'] as String?;
    final req = msg['request'];
    if (eventId == null || req is! Map) return;

    if (evName == 'user-questions/request' || evName == 'userQuestions/ask') {
      final parsed = parseAskQuestions(req);
      if (parsed.isNotEmpty) {
        _pendingAskQuestions[eventId] = parsed;
        if (!_askStream.isClosed) {
          _askStream.add((eventId: eventId, questions: parsed));
        }
      } else {
        unawaited(
          dsh.rejectRemoteEvent(
            eventId: eventId,
            code: 'INVALID_QUESTIONS',
            message: 'Client could not parse question payload',
          ).catchError((_) {}),
        );
      }
    } else if (evName == 'approval/request') {
      final toolName = (req['toolName'] as String?) ?? '工具调用';
      final reason = (req['reason'] as String?)?.trim() ?? '';
      final item = AskQuestionItem(
        id: 'approval',
        prompt: reason.isNotEmpty
            ? '需要工具执行授权（$toolName）：$reason'
            : 'Agent 请求执行工具「$toolName」，是否允许？',
        options: const [
          MapEntry('A', '允许本次执行'),
          MapEntry('B', '拒绝执行'),
        ],
        exactLabels: const {
          'A': 'allowed-once',
          'B': 'rejected',
        },
      );
      _pendingApprovalEventIds.add(eventId);
      _pendingAskQuestions[eventId] = [item];
      if (!_askStream.isClosed) {
        _askStream.add((eventId: eventId, questions: [item]));
      }
    }
  }

  static List<AskQuestionItem> parseAskQuestions(Map req) {
    final rawList = req['questions'];
    if (rawList is! List) return const [];
    final items = <AskQuestionItem>[];
    const letters = ['A', 'B', 'C', 'D', 'E', 'F'];
    for (var i = 0; i < rawList.length; i++) {
      final q = rawList[i];
      if (q is! Map) continue;
      final qId = (q['id'] as String?) ?? 'q_${i + 1}';
      final prompt = (q['question'] as String?) ?? '';
      final rawOpts = q['options'];
      final options = <MapEntry<String, String>>[];
      final exactLabels = <String, String>{};
      if (rawOpts is List) {
        for (var j = 0; j < rawOpts.length && j < letters.length; j++) {
          final opt = rawOpts[j];
          if (opt is Map) {
            final label = (opt['label'] as String?) ?? '';
            final desc = (opt['description'] as String?) ?? '';
            final text = desc.isNotEmpty ? '$label — $desc' : label;
            options.add(MapEntry(letters[j], text));
            exactLabels[letters[j]] = label;
          }
        }
      }
      items.add(AskQuestionItem(
        id: qId,
        prompt: prompt,
        options: options,
        exactLabels: exactLabels,
      ));
    }
    return items;
  }

  Future<void> answerAskEvent({
    required String eventId,
    required List<AskQuestionItem> answered,
  }) async {
    if (_pendingApprovalEventIds.contains(eventId)) {
      final choice = answered.firstOrNull?.selectedKey == 'A'
          ? 'allowed-once'
          : 'rejected';
      await dsh.answerRemoteEvent(eventId: eventId, answerValue: choice);
      _pendingApprovalEventIds.remove(eventId);
      _pendingAskQuestions.remove(eventId);
      return;
    }

    final answers = answered.map((item) {
      final selected = <String>[];
      String? custom;
      if (item.selectedKey == 'OTHER') {
        if (item.otherText.trim().isNotEmpty) custom = item.otherText.trim();
      } else if (item.selectedKey != null) {
        final rawLabel = item.exactLabels[item.selectedKey!];
        if (rawLabel != null && rawLabel.isNotEmpty) {
          selected.add(rawLabel);
        } else {
          final match = item.options
              .where((o) => o.key == item.selectedKey)
              .map((o) => o.value.split(' — ').first.trim())
              .toList();
          selected.addAll(match);
        }
      }
      return {
        'id': item.id,
        'selected': selected,
        'custom': ?custom,
      };
    }).toList();

    await dsh.answerRemoteEvent(
      eventId: eventId,
      answerValue: {'answers': answers},
    );
    _pendingAskQuestions.remove(eventId);
  }

  Future<void> cancelAskEvent(String eventId) async {
    final isApproval = _pendingApprovalEventIds.remove(eventId);
    _pendingAskQuestions.remove(eventId);
    try {
      if (isApproval) {
        await dsh.answerRemoteEvent(eventId: eventId, answerValue: 'rejected');
      } else {
        await dsh.rejectRemoteEvent(eventId: eventId);
      }
    } catch (_) {}
  }

  Future<void> cancelConversationPrompt(String convId) async {
    final sid = _sessionByConv[convId];
    if (sid == null) return;
    try {
      await dsh.cancelSession(sid);
    } catch (_) {}
  }

  void invalidateSettingsSync() {
    _hasSyncedDshSettings = false;
    _selectedModelByConv.clear();
  }

  Future<void> syncSettings({
    required List<ProviderConfig> providers,
    required RoleModelRouting routing,
    String? activeNovelId,
  }) {
    _pendingSyncArgs = (
      providers: List<ProviderConfig>.from(providers),
      routing: routing,
      activeNovelId: activeNovelId,
    );
    if (_inFlightSync != null) {
      _syncDirty = true;
      return _inFlightSync!;
    }
    Future<void> runLoop() async {
      do {
        _syncDirty = false;
        final args = _pendingSyncArgs!;
        await _syncSettingsImpl(
          providers: args.providers,
          routing: args.routing,
          activeNovelId: args.activeNovelId,
        );
      } while (_syncDirty && !_disposed);
    }

    final run = runLoop();
    _inFlightSync = run;
    return run.whenComplete(() {
      if (identical(_inFlightSync, run)) {
        _inFlightSync = null;
      }
    });
  }

  Future<void> _syncSettingsImpl({
    required List<ProviderConfig> providers,
    required RoleModelRouting routing,
    String? activeNovelId,
  }) async {
    // 1. PlotPilot LLM profiles & KV cache optimization toggle
    try {
      await plotpilot.saveLlmControl(
        buildPlotPilotLlmControlPayload(providers: providers, routing: routing),
      );
      await plotpilot.putKvCache(
        promptCacheEnabled: true,
        intraChapterPrefixCache: true,
        crossChapterStaticPrefixCache: routing.plotPilotCrossChapterCache,
      );
      if (activeNovelId != null && activeNovelId.isNotEmpty) {
        try {
          await plotpilot.updateAutoApproveMode(
            activeNovelId,
            !routing.preWriteReviewGate,
          );
        } catch (_) {
          // novel may not yet exist on PlotPilot side
        }
      }
    } catch (_) {
      // PlotPilot may still be booting
    }

    // 2. dsh credentials & custom provider routing
    lastSyncError = null;
    try {
      final connected = await ensureDshConnected();
      if (!connected) return;
      final dir = await dsh.listConfigurableProviders();
      final described = await dsh.describeSettings();
      final piAiNs = described.where((d) => d['ns'] == 'llm-pi-ai').firstOrNull;
      final piAiRev = piAiNs?['revision'] as int?;
      final piAiOps = <Map<String, dynamic>>[];

      for (final prov in providers) {
        final key = prov.apiKey.trim();
        if (key.isEmpty) continue;
        final keyRef = _deriveKeyRef(prov.id);
        await dsh.setCredential(keyRef, key);

        if (prov.id == 'deepseek') {
          // Only configure `llm-deepseek` (Anthropic Messages endpoint) when using DeepSeek official
          // host or an explicit `/anthropic` endpoint; never send custom OpenAI proxy keys to DeepSeek.
          final rawUrl = prov.baseUrl.trim();
          final lowUrl = rawUrl.toLowerCase();
          final useOfficialAnthropic = rawUrl.isEmpty ||
              lowUrl.contains('api.deepseek.com') ||
              lowUrl.contains('/anthropic');
          final deepseekDir = dir
              .where((row) => row['provider'] == 'deepseek-official')
              .firstOrNull;
          if (useOfficialAnthropic &&
              deepseekDir != null &&
              (deepseekDir['settingsNs'] as String?)?.isNotEmpty == true) {
            final ns = deepseekDir['settingsNs'] as String;
            final rev = described
                .where((d) => d['ns'] == ns)
                .firstOrNull?['revision'] as int?;
            final basePath =
                (deepseekDir['settingsPath'] as List?)?.cast<String>() ??
                    const <String>[];
            final anthropicUrl = rawUrl.contains('/anthropic')
                ? rawUrl
                : 'https://api.deepseek.com/anthropic';
            await dsh.mutateSettings(
              ns: ns,
              ops: [
                {'op': 'set', 'path': [...basePath, 'apiKeyEnv'], 'value': keyRef},
                {'op': 'set', 'path': [...basePath, 'baseURL'], 'value': anthropicUrl},
              ],
              expectedRevision: rev,
            );
          }
          // Register `deepseek` in `llm-pi-ai` (OpenAI completions) so real
          // fetched models work across OpenAI-compatible endpoints too.
          if (piAiNs != null) {
            final profile = buildPiAiProviderProfile(
              prov: prov,
              keyRef: keyRef,
              overrideApiType: 'openai-completions',
              overrideBaseUrl: _deepSeekOpenAiBaseUrl(prov.baseUrl),
            );
            piAiOps.add({
              'op': 'set',
              'path': ['providers', 'deepseek'],
              'value': profile,
            });
          }
          continue;
        }

        final matchedId = _builtinPiAiProviderId(prov);
        final matchedDir = dir
            .where((row) => row['provider'] == matchedId)
            .firstOrNull;
        if (matchedDir != null &&
            (matchedDir['settingsNs'] as String?)?.isNotEmpty == true) {
          final ns = matchedDir['settingsNs'] as String;
          final basePath =
              (matchedDir['settingsPath'] as List?)?.cast<String>() ??
                  const <String>[];
          final effectiveBase = prov.baseUrl.trim().isNotEmpty
              ? prov.baseUrl.trim()
              : defaultBaseUrlForProvider(prov.id);
          if (ns == 'llm-pi-ai') {
            piAiOps.add({
              'op': 'set',
              'path': [...basePath, 'apiKeyEnv'],
              'value': keyRef,
            });
            if (effectiveBase.isNotEmpty) {
              piAiOps.add({
                'op': 'set',
                'path': [...basePath, 'baseURL'],
                'value': effectiveBase,
              });
            }
            if (prov.models.isNotEmpty) {
              piAiOps.add({
                'op': 'set',
                'path': [...basePath, 'models'],
                'value': _encodePiAiModels(prov.models),
              });
            }
          } else {
            final rev = described
                .where((d) => d['ns'] == ns)
                .firstOrNull?['revision'] as int?;
            final ops = <Map<String, dynamic>>[
              {'op': 'set', 'path': [...basePath, 'apiKeyEnv'], 'value': keyRef},
              if (effectiveBase.isNotEmpty)
                {'op': 'set', 'path': [...basePath, 'baseURL'], 'value': effectiveBase},
            ];
            await dsh.mutateSettings(ns: ns, ops: ops, expectedRevision: rev);
          }
        } else if (piAiNs != null) {
          final effectiveBase = prov.baseUrl.trim().isNotEmpty
              ? prov.baseUrl.trim()
              : defaultBaseUrlForProvider(prov.id);
          if (effectiveBase.isNotEmpty) {
            final profile = buildPiAiProviderProfile(
              prov: prov,
              keyRef: keyRef,
              overrideBaseUrl: effectiveBase,
            );
            piAiOps.add({
              'op': 'set',
              'path': ['providers', prov.id],
              'value': profile,
            });
          }
        }
      }

      if (piAiNs != null && piAiOps.isNotEmpty) {
        await dsh.mutateSettings(
          ns: 'llm-pi-ai',
          ops: piAiOps,
          expectedRevision: piAiRev,
        );
      }

      // Sync subagent (`story_critic`) routing: empty auxModel inherits parent chat model.
      final subNs = described
          .where((d) => d['ns'] == 'subagent-model-selection-settings')
          .firstOrNull;
      if (subNs != null) {
        final subRev = subNs['revision'] as int?;
        final auxName = routing.auxModel.trim();
        final auxTarget = auxName.isEmpty
            ? null
            : resolveProviderAndModel(providers, auxName);
        final subOps = auxTarget == null
            ? <Map<String, dynamic>>[
                {'op': 'set', 'path': ['enabled'], 'value': false},
                {
                  'op': 'set',
                  'path': ['allowedModels'],
                  'value': <Map<String, dynamic>>[],
                },
                {'op': 'unset', 'path': ['defaultModel']},
              ]
            : <Map<String, dynamic>>[
                {'op': 'set', 'path': ['enabled'], 'value': true},
                {
                  'op': 'set',
                  'path': ['allowedModels'],
                  'value': [
                    {'provider': auxTarget.$1, 'model': auxTarget.$2},
                  ],
                },
                {
                  'op': 'set',
                  'path': ['defaultModel'],
                  'value': {'provider': auxTarget.$1, 'model': auxTarget.$2},
                },
              ];
        await dsh.mutateSettings(
          ns: 'subagent-model-selection-settings',
          ops: subOps,
          expectedRevision: subRev,
        );
      }

      _hasSyncedDshSettings = true;

      // Sync active model on current session if already attached
      for (final sessionId in _sessionByConv.values) {
        final target = resolveProviderAndModel(providers, routing.chatModel);
        if (target != null) {
          try {
            await _selectModelSafely(
              sessionId: sessionId,
              provider: target.$1,
              model: target.$2,
              thinkingIntensity: routing.thinkingIntensity,
            );
          } catch (e) {
            lastSyncError = e.toString();
          }
        }
      }
    } catch (e) {
      lastSyncError = e.toString();
    }
  }

  static Map<String, dynamic> buildPlotPilotLlmControlPayload({
    required List<ProviderConfig> providers,
    required RoleModelRouting routing,
  }) {
    final profiles = <Map<String, dynamic>>[];
    for (final p in providers) {
      if (!p.isConnected) continue;
      final protocol = p.protocol == 'anthropic'
          ? 'anthropic'
          : p.protocol == 'google'
              ? 'gemini'
              : 'openai';
      final defaultModel = p.models.isNotEmpty ? p.models.first.id : routing.writerModel;
      final base = p.baseUrl.trim().isNotEmpty
          ? p.baseUrl.trim()
          : defaultBaseUrlForProvider(p.id);
      profiles.add({
        'id': 'cj_${p.id}',
        'name': p.name,
        'preset_key': p.id == 'deepseek' ? 'deepseek' : 'custom-openai-compatible',
        'protocol': protocol,
        'base_url': base,
        'api_key': p.apiKey.trim(),
        'model': defaultModel,
      });
    }
    final writerResolved = _resolveProviderTuple(providers, routing.writerModel);
    final activeId = writerResolved != null
        ? 'cj_${writerResolved.$1}'
        : (profiles.isNotEmpty ? profiles.first['id'] : null);
    if (writerResolved != null && profiles.isNotEmpty) {
      final idx = profiles.indexWhere((m) => m['id'] == activeId);
      if (idx >= 0) {
        profiles[idx]['model'] = writerResolved.$3;
      }
    }
    return {
      'version': 1,
      'active_profile_id': activeId,
      'endpoint_mode': 'unified',
      'profiles': profiles,
    };
  }

  static String defaultBaseUrlForProvider(String providerId) {
    switch (providerId.toLowerCase()) {
      case 'deepseek':
        return 'https://api.deepseek.com/v1';
      case 'openai':
        return 'https://api.openai.com/v1';
      case 'anthropic':
        return 'https://api.anthropic.com';
      case 'google':
        return 'https://generativelanguage.googleapis.com/v1beta';
      case 'kimi':
        return 'https://api.moonshot.cn/v1';
      case 'qwen':
        return 'https://dashscope.aliyuncs.com/compatible-mode/v1';
      case 'glm':
        return 'https://open.bigmodel.cn/api/paas/v4';
      case 'minimax':
        return 'https://api.minimaxi.com/v1';
      case 'stepfun':
        return 'https://api.stepfun.com/v1';
      case 'xiaomi':
        return 'https://api.xiaomimimo.com/v1';
      case 'hunyuan':
        return 'https://api.hunyuan.cloud.tencent.com/v1';
      case 'volcengine':
        return 'https://ark.cn-beijing.volces.com/api/v3';
      case 'xai':
        return 'https://api.x.ai/v1';
      case 'openrouter':
        return 'https://openrouter.ai/api/v1';
      case 'mistral':
        return 'https://api.mistral.ai/v1';
      default:
        return '';
    }
  }

  static String _deepSeekOpenAiBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('/anthropic')) {
      return 'https://api.deepseek.com/v1';
    }
    return trimmed;
  }

  static int? _parsePositiveInt(String raw) {
    final cleaned = raw.trim().toLowerCase();
    if (cleaned.isEmpty) return null;
    final numMatch = RegExp(r'^(\d+(?:\.\d+)?)\s*(k|m)?$').firstMatch(cleaned);
    if (numMatch != null) {
      final base = double.tryParse(numMatch.group(1)!) ?? 0;
      final unit = numMatch.group(2);
      final mult = unit == 'm' ? 1000000 : (unit == 'k' ? 1000 : 1);
      final res = (base * mult).round();
      return res > 0 ? res : null;
    }
    final digits = RegExp(r'\d+').firstMatch(cleaned)?.group(0);
    if (digits != null) {
      final v = int.tryParse(digits);
      if (v != null && v > 0) return v;
    }
    return null;
  }

  static List<Map<String, dynamic>> _encodePiAiModels(List<ProviderModelSpec> models) {
    return models
        .where((m) => m.id.trim().isNotEmpty)
        .map((m) => <String, dynamic>{
              'id': m.id.trim(),
              'name': m.id.trim(),
              'contextWindow': _parsePositiveInt(m.contextWindow) ?? 128000,
              'maxTokens': _parsePositiveInt(m.maxOutput) ?? 8192,
            })
        .toList();
  }

  /// Build a `llm-pi-ai` provider entry matching DSH's Zod `PiAiProviderProfile` schema.
  static Map<String, dynamic> buildPiAiProviderProfile({
    required ProviderConfig prov,
    required String keyRef,
    String? overrideApiType,
    String? overrideBaseUrl,
  }) {
    final apiType = overrideApiType ??
        (prov.protocol == 'anthropic'
            ? 'anthropic-messages'
            : prov.protocol == 'google'
                ? 'google-generative-ai'
                : 'openai-completions');
    return <String, dynamic>{
      'displayName': prov.name.trim().isNotEmpty ? prov.name.trim() : prov.id,
      'apiKeyEnv': keyRef,
      'api': apiType,
      'baseURL': (overrideBaseUrl ?? prov.baseUrl).trim(),
      'models': _encodePiAiModels(prov.models),
    };
  }

  static String _builtinPiAiProviderId(ProviderConfig prov) {
    final url = prov.baseUrl.trim().toLowerCase();
    switch (prov.id) {
      case 'kimi':
        if (url.contains('kimi.com/coding')) return 'kimi-coding';
        if (url.contains('moonshot.ai')) return 'moonshotai';
        return 'moonshotai-cn';
      case 'glm':
        if (url.contains('/coding/')) return 'zai-coding-cn';
        return 'glm';
      case 'minimax':
        if (url.contains('/anthropic')) return 'minimax-cn';
        return 'minimax';
      default:
        return prov.id;
    }
  }

  static (String, String, String)? _resolveProviderTuple(
    List<ProviderConfig> providers,
    String displayModel,
  ) {
    final low = displayModel.trim().toLowerCase();
    bool isDeepSeekAnthropicEligible(ProviderConfig p) {
      final rawUrl = p.baseUrl.trim().toLowerCase();
      return rawUrl.isEmpty ||
          rawUrl.contains('api.deepseek.com') ||
          rawUrl.contains('/anthropic');
    }

    String dshProviderFor(ProviderConfig p, String modelId) {
      final lm = modelId.toLowerCase();
      if (p.id == 'deepseek') {
        if (isDeepSeekAnthropicEligible(p) &&
            (lm == 'deepseek-flash' ||
                lm == 'deepseek-v4-flash' ||
                lm == 'deepseek-v4-pro')) {
          return 'deepseek-official';
        }
        return 'deepseek';
      }
      return _builtinPiAiProviderId(p);
    }

    if (low.isNotEmpty) {
      for (final p in providers) {
        if (!p.isConnected) continue;
        for (final m in p.models) {
          if (m.id.trim().toLowerCase() == low) {
            final exactId = m.id.trim();
            return (p.id, dshProviderFor(p, exactId), exactId);
          }
        }
      }
    }
    final ds = providers.where((p) => p.id == 'deepseek' && p.isConnected).firstOrNull;
    if (ds != null && ds.models.isNotEmpty) {
      final firstId = ds.models.first.id.trim();
      return (ds.id, dshProviderFor(ds, firstId), firstId);
    }
    final any = providers.where((p) => p.isConnected && p.models.isNotEmpty).firstOrNull;
    if (any != null) {
      final firstId = any.models.first.id.trim();
      return (any.id, dshProviderFor(any, firstId), firstId);
    }
    return null;
  }

  static (String, String)? resolveProviderAndModel(
    List<ProviderConfig> providers,
    String displayModel,
  ) {
    final t = _resolveProviderTuple(providers, displayModel);
    return t == null ? null : (t.$2, t.$3);
  }

  static String mapThinkingEffort(String uiLevel, {String? provider}) {
    final isDeepSeekOfficial = provider == 'deepseek-official';
    switch (uiLevel.trim()) {
      case '关闭':
      case '关':
      case 'off':
        return 'off';
      case '低':
      case 'low':
        return 'low';
      case '高':
        return isDeepSeekOfficial || provider == null ? 'high' : 'medium';
      case '极致':
      default:
        return isDeepSeekOfficial || provider == null ? 'max' : 'high';
    }
  }

  Future<void> _selectModelSafely({
    required String sessionId,
    required String provider,
    required String model,
    required String thinkingIntensity,
  }) async {
    final effort = mapThinkingEffort(thinkingIntensity, provider: provider);
    try {
      await dsh.selectModel(
        sessionId: sessionId,
        provider: provider,
        model: model,
        reasoningEffort: effort,
      );
    } on DshRpcException catch (e) {
      if (e.message.contains('UNSUPPORTED_REASONING_EFFORT') ||
          e.message.contains('reasoning effort')) {
        // Fallback cleanly when a custom/non-reasoning model rejects effort settings.
        await dsh.selectModel(
          sessionId: sessionId,
          provider: provider,
          model: model,
        );
      } else {
        rethrow;
      }
    }
  }

  static String _deriveKeyRef(String providerId) {
    final cleaned = providerId.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
    return '${cleaned}_API_KEY';
  }

  Future<List<String>> fetchProviderModels(ProviderConfig prov) async {
    final effectiveBase = prov.baseUrl.trim().isNotEmpty
        ? prov.baseUrl.trim()
        : defaultBaseUrlForProvider(prov.id);
    return plotpilot.fetchModels(
      protocol: prov.protocol,
      apiKey: prov.apiKey,
      baseUrl: effectiveBase,
    );
  }

  Future<void> ensureNovelExists(NovelProject novel) async {
    final list = await plotpilot.listNovels();
    final exists = list.any((n) => n['id'] == novel.id || n['novel_id'] == novel.id);
    if (!exists) {
      await plotpilot.createNovel(
        novelId: novel.id,
        title: novel.title,
        genre: novel.genre,
        premise: novel.subtitle,
      );
    }
  }

  Future<LiveNovelSnapshot> fetchNovelSnapshot(String novelId) async {
    final chaptersRawFuture = plotpilot.listChapters(novelId);
    final results = await Future.wait<dynamic>([
      plotpilot.getKvCache(),
      chaptersRawFuture,
      plotpilot.getKnowledge(novelId),
      plotpilot.getCastGraph(novelId),
      plotpilot.getBible(novelId),
      plotpilot.listForeshadows(novelId),
      plotpilot.listTriples(novelId),
      plotpilot.listSnapshots(novelId),
      plotpilot.getAutopilotStatus(novelId),
      plotpilot.getWorldbuilding(novelId),
      plotpilot.getStoryStructure(novelId),
      plotpilot.listBreakpoints(novelId),
      plotpilot.getNovel(novelId).catchError((_) => <String, dynamic>{}),
    ]);
    final kv = results[0] as Map<String, dynamic>;
    final stats = (kv['stats'] as Map?)?.cast<String, dynamic>() ?? const {};
    final hitRatio = ((stats['cache_hit_ratio'] as num?) ?? 0.0).toDouble();

    final chaptersRaw = results[1] as List<Map<String, dynamic>>;
    final knowledgeRaw = results[2] as Map<String, dynamic>;
    final beatsByChapter = <int, List<String>>{};
    final knChapters = knowledgeRaw['chapters'];
    if (knChapters is List) {
      for (final item in knChapters.whereType<Map>()) {
        final cid = (item['chapter_id'] as num?)?.toInt();
        final mb = item['micro_beats'];
        if (cid != null && mb is List) {
          final descList = mb
              .map((b) => b is Map ? (b['description']?.toString() ?? '') : b.toString())
              .where((s) => s.trim().isNotEmpty)
              .toList();
          if (descList.isNotEmpty) beatsByChapter[cid] = descList;
        }
      }
    }
    final chapters = chaptersRaw.map((m) {
      final numVal = (m['number'] as num?)?.toInt() ?? 1;
      final body = (m['content'] as String?) ?? '';
      final beatsRaw = m['micro_beats'];
      final directBeats = beatsRaw is List
          ? beatsRaw
              .map((b) => b is Map ? (b['description']?.toString() ?? '') : b.toString())
              .where((s) => s.isNotEmpty)
              .toList()
          : const <String>[];
      final beats = directBeats.isNotEmpty
          ? directBeats
          : (beatsByChapter[numVal] ?? const <String>[]);
      return ChapterItem(
        number: numVal,
        volumeLabel: '第 ${numVal.toString().padLeft(2, '0')} 章',
        title: (m['title'] as String?) ?? '未命名章节',
        statusLabel: _mapChapterStatus((m['status'] as String?) ?? 'draft'),
        wordCount: (m['word_count'] as num?)?.toInt() ?? body.length,
        tensionScore: ((m['tension_score'] as num?) ?? 0.0).toDouble(),
        goal: (m['goal'] as String?) ?? '',
        conflict: (m['conflict'] as String?) ?? '',
        hook: (m['hook'] as String?) ?? '',
        generationHint: (m['generation_hint'] as String?) ?? '',
        microBeats: beats,
        bodyText: body,
      );
    }).toList();

    final castRaw = results[3] as Map<String, dynamic>;
    final castChars = (castRaw['characters'] as List?) ?? const [];
    final bibleRaw = results[4] as Map<String, dynamic>;
    final bibleChars = (bibleRaw['characters'] as List?) ?? const [];
    final rawIdRe = RegExp(r'^(char|c)_\d+$');
    final charsRaw = (bibleChars.isNotEmpty ? bibleChars : castChars)
        .where((item) {
          if (item is! Map) return false;
          final name = (item['name'] ?? '').toString().trim();
          return name.isNotEmpty && !rawIdRe.hasMatch(name);
        })
        .toList();
    final palette = [
      (const Color(0xFF3F4B5E), const Color(0xFF1A2029)),
      (const Color(0xFF8D7A5F), const Color(0xFF4A3C2B)),
      (const Color(0xFF577379), const Color(0xFF243134)),
      (const Color(0xFF71505A), const Color(0xFF2C1A20)),
    ];
    final characters = <CharacterProfile>[];
    for (var i = 0; i < charsRaw.length; i++) {
      final ch = charsRaw[i];
      if (ch is! Map) continue;
      final colors = palette[i % palette.length];
      final voice = (ch['traits'] ?? ch['verbal_tic'] ?? ch['core_belief'] ?? '')
          .toString()
          .trim();
      final psyche = (ch['note'] ??
              ch['core_motivation'] ??
              ch['personality'] ??
              ch['description'] ??
              '')
          .toString()
          .trim();
      final hidden = (ch['hidden_profile'] ?? '').toString().trim();
      characters.add(CharacterProfile(
        id: (ch['id'] as String?) ?? 'ch_$i',
        name: (ch['name'] as String?) ?? '角色',
        roleSummary: (ch['role'] as String?) ?? '',
        tags: [if ((ch['role'] as String?)?.isNotEmpty == true) ch['role'] as String],
        c1: colors.$1,
        c2: colors.$2,
        isCurrentPov: i == 0,
        voiceStyle: voice,
        psycheState: psyche,
        povBoundary: hidden,
      ));
    }

    final fsRaw = results[5] as List<Map<String, dynamic>>;
    const impLabels = {
      'low': '低',
      'medium': '中',
      'high': '高',
      'critical': '关键',
    };
    final foreshadows = fsRaw.map((f) {
      final title = (f['title'] as String?) ??
          (f['name'] as String?) ??
          (f['question'] as String?) ??
          '伏笔';
      final statusStr = (f['status'] as String?)?.toLowerCase() ?? '';
      final resolved = statusStr == 'resolved' ||
          statusStr == 'consumed' ||
          f['resolved'] == true;
      final chapterNum = f['planted_chapter'] ?? f['chapter'];
      final resolveCh = f['suggested_resolve_chapter'];
      final impKey = (f['importance'] as String?)?.toLowerCase() ?? '';
      final parts = <String>[];
      parts.add(chapterNum != null ? '第 $chapterNum 章埋' : '伏笔台账');
      if (resolveCh != null && !resolved) parts.add('拟第 $resolveCh 章收');
      final impLabel = impLabels[impKey];
      if (impLabel != null && impKey != 'medium') parts.add(impLabel);
      return ForeshadowItem(
        id: (f['id'] as String?) ?? title,
        glyph: title.isNotEmpty ? String.fromCharCode(title.runes.first) : '伏',
        title: title,
        subtitle: parts.join(' · '),
        status: resolved ? '已回收' : '未回收',
        detail: (f['description'] as String?) ??
            (f['content'] as String?) ??
            (f['question'] as String?) ??
            '',
      );
    }).toList();

    final charIdToName = <String, String>{
      for (final ch in characters)
        if (ch.id.trim().isNotEmpty && ch.name.trim().isNotEmpty)
          ch.id.trim(): ch.name.trim(),
    };
    String resolveTripleLabel(String raw) {
      final trimmed = raw.trim();
      return charIdToName[trimmed] ?? trimmed;
    }

    final triplesRaw = results[6] as List<Map<String, dynamic>>;
    final triples = triplesRaw.map((t) {
      final subj = resolveTripleLabel(
        (t['subject'] ?? t['subject_id'] ?? t['subject_name'] ?? '').toString(),
      );
      final rel = (t['predicate'] ?? t['relation'] ?? '').toString();
      final obj = resolveTripleLabel(
        (t['object'] ?? t['object_id'] ?? t['object_name'] ?? '').toString(),
      );
      return KnowledgeTriple(
        id: (t['id'] as String?) ?? '${subj}_$obj',
        subject: subj,
        relation: rel,
        object: obj,
        chapterNumber: (t['chapter_number'] as num?)?.toInt() ?? 1,
        confirmed: (t['confirmed'] as bool?) ?? true,
      );
    }).toList();

    final snapsRaw = results[7] as List<Map<String, dynamic>>;
    final snapshots = snapsRaw.map((s) {
      return SnapshotRecord(
        id: (s['id'] as String?) ?? '',
        chapterNumber: (s['chapter_pointers'] is List && (s['chapter_pointers'] as List).isNotEmpty)
            ? int.tryParse((s['chapter_pointers'] as List).first.toString()) ?? 1
            : 1,
        label: (s['name'] as String?) ?? '快照',
        timestamp: (s['created_at'] as String?) ?? '',
        trigger: (s['trigger_type'] as String?) ?? 'AUTO',
      );
    }).toList();

    final apStatus = results[8] as Map<String, dynamic>;

    final worldRaw = results[9] as Map<String, dynamic>;
    final worldDimensions = _parseWorldbuilding(worldRaw);

    final structureRaw = results[10] as Map<String, dynamic>;
    final storylines = _parseStorylines(structureRaw, chapters.length);

    final bpRaw = results[11] as List<Map<String, dynamic>>;
    final breakpoints = bpRaw.map((b) {
      return LogicBreakpointItem(
        id: (b['id'] as String?) ?? '${b['title']}_${b['chapter_number']}',
        severity: (b['severity'] as String?) ?? '高危',
        title: (b['title'] as String?) ?? '逻辑断点',
        description:
            (b['description'] as String?) ?? (b['summary'] as String?) ?? '',
        chapterNumber: (b['chapter_number'] as num?)?.toInt() ?? 1,
      );
    }).toList();

    final reviewGate = (apStatus['review_gate'] as Map?)?.cast<String, dynamic>();
    final needsReview = (apStatus['autopilot_status'] == 'paused_for_review') ||
        (apStatus['current_stage'] == 'paused_for_review') ||
        (apStatus['needs_review'] == true) ||
        (apStatus['requires_ai_review'] == true);
    final reviewSessionId =
        ((apStatus['active_invocation_session_id'] ?? reviewGate?['session_id'])
                    ?.toString() ??
                '')
            .trim();
    final reviewInvocationStatus =
        ((apStatus['active_invocation_status'] ?? reviewGate?['status'])
                    ?.toString() ??
                '')
            .trim();
    final reviewOperation =
        ((apStatus['active_invocation_operation'] ?? reviewGate?['operation'])
                    ?.toString() ??
                '')
            .trim();

    final novelMeta = results[12] as Map<String, dynamic>;
    final fetchedTitle = (novelMeta['title'] as String?)?.trim();
    return LiveNovelSnapshot(
      novelTitle: (fetchedTitle != null && fetchedTitle.isNotEmpty)
          ? fetchedTitle
          : null,
      chapters: chapters,
      characters: characters,
      worldDimensions: worldDimensions,
      storylines: storylines,
      foreshadows: foreshadows,
      triples: triples,
      breakpoints: breakpoints,
      snapshots: snapshots,
      autopilotStatus: (apStatus['autopilot_status'] as String?) ?? 'idle',
      needsReview: needsReview,
      reviewSessionId: reviewSessionId,
      reviewInvocationStatus: reviewInvocationStatus,
      reviewOperation: reviewOperation,
      activeChapterNumber:
          (apStatus['current_chapter_number'] as num?)?.toInt() ??
              (apStatus['current_chapter'] as num?)?.toInt() ??
              (chapters.isNotEmpty
                  ? chapters
                      .firstWhere(
                        (c) => c.statusLabel != '初稿' && c.statusLabel != '二稿',
                        orElse: () => chapters.last,
                      )
                      .number
                  : 1),
      plotPilotCacheHitRate: hitRatio,
    );
  }

  static List<WorldDimensionItem> _parseWorldbuilding(Map<String, dynamic> raw) {
    if (raw.isEmpty) return const [];
    const specs = [
      ('core_rules', '核心法则', [('power_system', '力量体系'), ('physics_rules', '物理规则'), ('magic_tech', '超凡科技')]),
      ('geography', '地理生态', [('terrain', '地形地貌'), ('climate', '气候天象'), ('resources', '物产资源'), ('ecology', '生物群落')]),
      ('society', '社会结构', [('politics', '政治势力'), ('economy', '经济秩序'), ('class_system', '阶层关系')]),
      ('culture', '历史文化', [('history', '重大历史'), ('religion', '信仰思潮'), ('taboos', '民俗禁忌')]),
      ('daily_life', '沉浸感细节', [('food_clothing', '饮食服饰'), ('language_slang', '行话俗语'), ('entertainment', '市井娱乐')]),
    ];
    final items = <WorldDimensionItem>[];
    for (final (key, title, fields) in specs) {
      final section = raw[key];
      if (section is! Map) continue;
      for (final (fk, ft) in fields) {
        final v = (section[fk]?.toString() ?? '').trim();
        if (v.isNotEmpty) {
          items.add(WorldDimensionItem(dimension: title, fieldName: ft, value: v));
        }
      }
    }
    return items;
  }

  static List<StorylineBranch> _parseStorylines(
    Map<String, dynamic> raw,
    int fallbackChapterCount,
  ) {
    final treeMap = raw['tree'] is Map ? (raw['tree'] as Map) : null;
    final rawNodes = raw['nodes'] ??
        treeMap?['nodes'] ??
        raw['storylines'] ??
        raw['children'];
    if (rawNodes is! List || rawNodes.isEmpty) return const [];
    final palette = [
      const Color(0xFF14141A),
      const Color(0xFF555562),
      const Color(0xFF8C8C98),
    ];
    final flat = <Map>[];
    void collect(List nodes) {
      for (final node in nodes) {
        if (node is! Map) continue;
        flat.add(node);
        final children = node['children'];
        if (children is List && children.isNotEmpty) collect(children);
      }
    }

    collect(rawNodes);
    final out = <StorylineBranch>[];
    for (var i = 0; i < flat.length; i++) {
      final node = flat[i];
      final title = (node['title'] as String?) ?? (node['name'] as String?) ?? '故事线 ${i + 1}';
      final chapters = (node['chapter_count'] as num?)?.toInt() ??
          (node['chapters'] is List ? (node['chapters'] as List).length : fallbackChapterCount);
      out.add(StorylineBranch(
        id: (node['id'] as String?) ?? 'sl_$i',
        title: title,
        typeLabel: (node['node_type'] as String?) ?? (i == 0 ? '主线' : '支线'),
        chapterRange: chapters > 0 ? '$chapters 章' : '规划中',
        summary: (node['summary'] as String?) ?? (node['description'] as String?) ?? '',
        accentColor: palette[i % palette.length],
      ));
    }
    return out;
  }

  static String _mapChapterStatus(String raw) {
    switch (raw) {
      case 'completed':
      case 'approved':
        return '初稿';
      case 'reviewed':
        return '二稿';
      case 'draft':
        return '草稿';
      default:
        return '未生成';
    }
  }

  Future<String> _getOrCreateSession({
    required String convId,
    required String novelId,
  }) {
    final existing = _sessionByConv[convId];
    if (existing != null) return Future.value(existing);
    final inflight = _creatingSessionByConv[convId];
    if (inflight != null) return inflight;
    final epoch = _sessionEpochByConv[convId] ?? 0;
    final safeNovelId = novelId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final novelDir = '/root/cangjie-data/workspaces/${safeNovelId.isEmpty ? "default" : safeNovelId}';
    final task = dsh.createSession(cwd: novelDir, agentPreset: 'cangjie').then((sid) {
      if ((_sessionEpochByConv[convId] ?? 0) == epoch) {
        _sessionByConv[convId] = sid;
        onSessionBound?.call(convId, sid);
      }
      return sid;
    }).whenComplete(() {
      _creatingSessionByConv.remove(convId);
    });
    _creatingSessionByConv[convId] = task;
    return task;
  }

  _PersistentFollow _ensurePersistentFollow(String sessionId) {
    final existing = _followsBySession[sessionId];
    if (existing != null && !existing.closed) return existing;
    final follow = _PersistentFollow(sessionId);
    _followsBySession[sessionId] = follow;
    follow.sub = dsh
        .followSession(
      sessionId,
      onSnapshot: () {
        if (!follow.snapshotReady.isCompleted) {
          follow.snapshotReady.complete();
        }
      },
    )
        .listen(
      (frame) {
        if (follow.closed) return;
        if (frame['type'] == 'snapshot') return;
        follow.onFrame?.call(frame);
      },
      onError: (e) {
        follow.closed = true;
        if (_followsBySession[sessionId] == follow) {
          _followsBySession.remove(sessionId);
        }
        if (!follow.snapshotReady.isCompleted) {
          follow.snapshotReady.complete();
        }
        final handler = follow.onFrame;
        follow.onFrame = null;
        handler?.call({'type': 'stream_error', 'error': e.toString()});
      },
      onDone: () {
        follow.closed = true;
        if (_followsBySession[sessionId] == follow) {
          _followsBySession.remove(sessionId);
        }
        if (!follow.snapshotReady.isCompleted) {
          follow.snapshotReady.complete();
        }
        follow.onFrame?.call({'type': 'stream_closed'});
      },
    );
    return follow;
  }

  void _evictInactiveFollows({required String keepSessionId}) {
    final staleIds = _followsBySession.entries
        .where((e) => e.key != keepSessionId && e.value.onFrame == null)
        .map((e) => e.key)
        .toList();
    for (final sid in staleIds) {
      _followsBySession.remove(sid)?.close();
    }
  }

  Future<void> _ensureModelSelected({
    required String convId,
    required String sessionId,
    required String provider,
    required String model,
    required String thinkingIntensity,
  }) async {
    final selKey = '$provider::$model::$thinkingIntensity';
    if (_selectedModelByConv[convId] == selKey) return;
    final inflight = _selectingModelByConv[convId];
    if (inflight != null) {
      await inflight;
      if (_selectedModelByConv[convId] == selKey) return;
    }
    final task = () async {
      await _selectModelSafely(
        sessionId: sessionId,
        provider: provider,
        model: model,
        thinkingIntensity: thinkingIntensity,
      );
      _selectedModelByConv[convId] = selKey;
    }();
    _selectingModelByConv[convId] = task;
    try {
      await task;
    } finally {
      if (identical(_selectingModelByConv[convId], task)) {
        _selectingModelByConv.remove(convId);
      }
    }
  }

  /// Pre-create and persistently follow the dsh session for the active conversation
  /// (matching Official DSH Web/Desktop) so preset composition & activation stay warm.
  Future<void> warmupSession({
    required String convId,
    required String novelId,
    required List<ProviderConfig> providers,
    required String selectedModel,
    required String thinkingIntensity,
  }) async {
    try {
      if (!providers.any((p) => p.isConnected)) return;
      final connected = await ensureDshConnected();
      if (!connected) return;
      final pendingSync = _inFlightSync;
      if (pendingSync != null) {
        await pendingSync;
      }
      if (!_hasSyncedDshSettings) return;
      if (!_ensuredWorkspaces.contains(novelId)) {
        await runtime.ensureWorkspace(novelId);
        _ensuredWorkspaces.add(novelId);
      }
      final sessionId = await _getOrCreateSession(convId: convId, novelId: novelId);
      final target = resolveProviderAndModel(providers, selectedModel);
      if (target != null) {
        await _ensureModelSelected(
          convId: convId,
          sessionId: sessionId,
          provider: target.$1,
          model: target.$2,
          thinkingIntensity: thinkingIntensity,
        );
      }
      _evictInactiveFollows(keepSessionId: sessionId);
      final follow = _ensurePersistentFollow(sessionId);
      if (!follow.snapshotReady.isCompleted) {
        await follow.snapshotReady.future
            .timeout(const Duration(seconds: 4), onTimeout: () {});
      }
    } catch (_) {
      // Warmup is best-effort only.
    }
  }

  /// Send a user prompt to live `dsh` and yield incremental UI turn events.
  Stream<DshTurnEvent> sendChatPrompt({
    required String convId,
    required String novelId,
    String? novelTitle,
    required String promptText,
    required List<RefAttachment> refs,
    required List<ProviderConfig> providers,
    required String selectedModel,
    required String thinkingIntensity,
    RoleModelRouting? fullRouting,
    String? requestId,
    String mode = 'queue',
  }) async* {
    final sw = Stopwatch()..start();
    var loggedThinkStart = false;
    var loggedThinkDelta = false;
    var loggedTextDelta = false;
    void markLat(String stage) {
      debugPrint('[CJ_LAT] $stage=${sw.elapsedMilliseconds}ms');
    }

    final hasUsableProvider = providers.any((p) => p.isConnected);
    if (!hasUsableProvider) {
      yield const DshTurnEvent(
        kind: 'error',
        text: '当前尚未配置可用的模型 API 密钥。请点左上角菜单 -> 左下角「设置」填入 DeepSeek / OpenAI / Anthropic 或自定义中转 API Key 后重试。',
      );
      yield const DshTurnEvent(kind: 'done');
      return;
    }

    final connected = await ensureDshConnected();
    markLat('connected');
    if (!connected) {
      final st = await runtime.getStatus();
      yield DshTurnEvent(
        kind: 'error',
        text: '本地双核内核仍在准备中（${st.message}）。请稍候几秒重试，或查看右上/左下设置里的运行状态。',
      );
      yield const DshTurnEvent(kind: 'done');
      return;
    }

    final pendingSync = _inFlightSync;
    if (pendingSync != null) {
      await pendingSync;
    }
    if (!_hasSyncedDshSettings) {
      await syncSettings(
        providers: providers,
        routing: fullRouting ??
            RoleModelRouting(
              chatModel: selectedModel,
              thinkingIntensity: thinkingIntensity,
            ),
        activeNovelId: novelId,
      );
    }

    if (!_ensuredWorkspaces.contains(novelId)) {
      await runtime.ensureWorkspace(novelId);
      _ensuredWorkspaces.add(novelId);
    }

    var sessionId = await _getOrCreateSession(convId: convId, novelId: novelId);
    markLat('session');

    final target = resolveProviderAndModel(providers, selectedModel);
    if (target == null) {
      yield const DshTurnEvent(
        kind: 'error',
        text: '当前未找到可用的已配置模型。请在左上角菜单 -> 设置中填入 API 密钥并添加或拉取至少一个模型。',
      );
      yield const DshTurnEvent(kind: 'done');
      return;
    }

    try {
      await _ensureModelSelected(
        convId: convId,
        sessionId: sessionId,
        provider: target.$1,
        model: target.$2,
        thinkingIntensity: thinkingIntensity,
      );
    } on DshRpcException catch (e) {
      if (e.code == 'session/not-found' || e.message.contains('session/not-found')) {
        releaseConversationSession(convId);
        sessionId = await _getOrCreateSession(convId: convId, novelId: novelId);
        await _ensureModelSelected(
          convId: convId,
          sessionId: sessionId,
          provider: target.$1,
          model: target.$2,
          thinkingIntensity: thinkingIntensity,
        );
      } else {
        yield DshTurnEvent(
          kind: 'error',
          text: '无法切换到模型 ${target.$1}/${target.$2}：$e',
        );
        yield const DshTurnEvent(kind: 'done');
        return;
      }
    } catch (e) {
      yield DshTurnEvent(
        kind: 'error',
        text: '无法切换到模型 ${target.$1}/${target.$2}：$e',
      );
      yield const DshTurnEvent(kind: 'done');
      return;
    }
    markLat('model');

    final reqId = (requestId != null && requestId.isNotEmpty)
        ? requestId
        : DshClient.generateRequestId();
    final refBlock = refs.isEmpty
        ? ''
        : '${refs.map((r) => '[引用:${r.label}] ${r.payload ?? ""}').join('\n')}\n\n';
    final cleanTitle = (novelTitle ?? '').trim();
    final contextHeader = cleanTitle.isNotEmpty
        ? '[当前项目书名: 《$cleanTitle》 | PlotPilot项目ID: $novelId | 对话中请只称呼书名，勿向用户直呼内部ID；仅允许操作本项目，禁止跨小说读写]'
        : '[PlotPilot项目ID: $novelId | 对话中请勿向用户直呼内部ID；仅允许操作本项目，禁止跨小说读写]';
    final fullPrompt = '$contextHeader\n$refBlock$promptText';

    final streamSubController = StreamController<DshTurnEvent>();
    String? lastAttemptError;
    var currentStep = 1;
    var hadChunkTextThisStep = false;
    final toolIdByBlockIndex = <int, String>{};

    void handleFrame(Map<String, dynamic> frame) {
      if (streamSubController.isClosed) return;
      final t = frame['type'];
      if (t == 'stream_error') {
        final errText = frame['error']?.toString() ?? 'DSH 流传输中断';
        streamSubController.add(DshTurnEvent(
          kind: 'error',
          text: '模型流式传输失败：$errText',
        ));
        streamSubController.add(const DshTurnEvent(kind: 'done'));
        return;
      }
      if (t == 'stream_closed') {
        streamSubController.add(const DshTurnEvent(kind: 'done'));
        return;
      }
      if (t == 'assistant-stream') {
        final inner = frame['frame'];
        if (inner is! Map) return;
        final innerType = inner['type'];
        if (innerType == 'start') {
          currentStep = (inner['step'] as num?)?.toInt() ?? currentStep;
          hadChunkTextThisStep = false;
          toolIdByBlockIndex.clear();
          streamSubController.add(
            DshTurnEvent(kind: 'step_start', id: 'step_$currentStep'),
          );
        } else if (innerType == 'chunk') {
          final chunk = inner['chunk'];
          if (chunk is Map) {
            final kind = chunk['type'];
            final blockIdx = (chunk['index'] as num?)?.toInt();
            if (kind == 'block-start') {
              final bt = chunk['blockType']?.toString();
              if (bt == 'reasoning' || bt == 'thinking') {
                streamSubController.add(DshTurnEvent(
                  kind: 'thinking_start',
                  id: 'step_$currentStep',
                ));
              } else if (bt == 'tool-call' || bt == 'tool_use') {
                // DSH `block-start` carries only `{index, blockType}` without id/name;
                // wait for `tool-call-delta` unless an explicit id was included.
                final explicitId = (chunk['id'] as String?)?.trim() ?? '';
                if (explicitId.isNotEmpty) {
                  if (blockIdx != null) {
                    toolIdByBlockIndex[blockIdx] = explicitId;
                  }
                  streamSubController.add(DshTurnEvent(
                    kind: 'tool_delta',
                    id: explicitId,
                    toolName: chunk['name']?.toString(),
                    toolInput: '',
                  ));
                }
              }
            } else if (kind == 'reasoning-delta' || kind == 'thinking-delta') {
              final delta = (chunk['text'] as String?) ??
                  (chunk['delta'] as String?) ??
                  '';
              if (delta.isNotEmpty) {
                streamSubController.add(DshTurnEvent(
                  kind: 'thinking',
                  id: 'step_$currentStep',
                  text: delta,
                ));
              }
            } else if (kind == 'text-delta') {
              final delta = (chunk['text'] as String?) ??
                  (chunk['delta'] as String?) ??
                  '';
              if (delta.isNotEmpty) {
                hadChunkTextThisStep = true;
                streamSubController.add(DshTurnEvent(
                  kind: 'text',
                  id: 'step_$currentStep',
                  text: delta,
                ));
              }
            } else if (kind == 'tool-call-delta') {
              final rawId = chunk['id']?.toString().trim() ?? '';
              final mappedId = rawId.isNotEmpty
                  ? rawId
                  : (blockIdx != null ? toolIdByBlockIndex[blockIdx] : null);
              if (mappedId == null || mappedId.isEmpty) return;
              if (blockIdx != null && rawId.isNotEmpty) {
                toolIdByBlockIndex[blockIdx] = rawId;
              }
              final argsDelta = (chunk['argumentsDelta'] as String?) ??
                  (chunk['delta'] as String?) ??
                  '';
              streamSubController.add(DshTurnEvent(
                kind: 'tool_delta',
                id: mappedId,
                toolName: chunk['name']?.toString(),
                toolInput: argsDelta,
              ));
            } else if (kind == 'error') {
              final errMsg = chunk['error'] is Map
                  ? (chunk['error']['message']?.toString())
                  : chunk['error']?.toString();
              if (errMsg != null && errMsg.trim().isNotEmpty) {
                lastAttemptError = errMsg.trim();
              }
            }
          }
        }
      } else if (t == 'event') {
        final ev = frame['event'];
        if (ev is! Map) return;
        final evType = ev['type'];
        final data = ev['data'];
        if (evType == 'user/message' && data is Map) {
          final src = data['source'];
          final echoedId = src is Map ? src['requestId']?.toString() : null;
          if (echoedId != null && echoedId == reqId) {
            streamSubController.add(DshTurnEvent(kind: 'user_ack', id: echoedId));
          }
        } else if (evType == 'turn/start') {
          streamSubController.add(const DshTurnEvent(kind: 'turn_start'));
        } else if (evType == 'step/start' && data is Map) {
          currentStep = (data['step'] as num?)?.toInt() ?? (currentStep + 1);
          hadChunkTextThisStep = false;
          toolIdByBlockIndex.clear();
          streamSubController.add(
            DshTurnEvent(kind: 'step_start', id: 'step_$currentStep'),
          );
        } else if (evType == 'assistant/message' && data is Map) {
          final stepTag = 'step_${(data['step'] as num?)?.toInt() ?? currentStep}';
          for (final evOut in extractEventsFromAssistantMessage(
            data,
            stepId: stepTag,
            skipTextIfStreamed: hadChunkTextThisStep,
          )) {
            streamSubController.add(evOut);
          }
        } else if (evType == 'tool/call' && data is Map) {
          final callId = (data['callId'] ?? data['id'])?.toString();
          final name = (data['name'] ?? data['toolName'])?.toString() ?? 'tool';
          final rawArgs = data['arguments'] ?? data['input'] ?? data['args'];
          final inputStr = rawArgs is String
              ? rawArgs
              : jsonEncode(rawArgs ?? const {});
          streamSubController.add(DshTurnEvent(
            kind: 'tool_start',
            id: callId,
            toolName: name,
            toolInput: inputStr,
          ));
        } else if (evType == 'tool/result' && data is Map) {
          final msgMap = data['message'] is Map ? data['message'] as Map : null;
          final callId =
              (data['callId'] ?? data['toolCallId'] ?? msgMap?['toolCallId'])
                  ?.toString();
          final outStr = _extractToolResultOutput(data);
          streamSubController.add(DshTurnEvent(
            kind: 'tool_done',
            id: callId,
            toolOutput: outStr,
          ));
        } else if (evType == 'assistant/attempt' && data is Map) {
          final err = extractTurnError(data);
          if (err != null && err.isNotEmpty) {
            lastAttemptError = err;
          }
        } else if (evType == 'turn/end') {
          final turnErr = data is Map
              ? (extractTurnError(data) ??
                  ((data['reason'] is Map && data['reason']['kind'] == 'error')
                      ? lastAttemptError
                      : null))
              : lastAttemptError;
          if (turnErr != null && turnErr.trim().isNotEmpty) {
            streamSubController.add(DshTurnEvent(
              kind: 'error',
              text: '模型调用失败：${turnErr.trim()}',
            ));
          }
          streamSubController.add(const DshTurnEvent(kind: 'done'));
        } else if (evType == 'agent/error' && data is Map) {
          streamSubController.add(DshTurnEvent(
            kind: 'error',
            text: extractTurnError(data) ?? jsonEncode(data),
          ));
          streamSubController.add(const DshTurnEvent(kind: 'done'));
        }
      }
    }

    // Register frame handler and open follow without blocking sendPrompt on the
    // initial snapshot barrier (mirrors dsh-go's eager watch + direct prompt send).
    var follow = _ensurePersistentFollow(sessionId);
    follow.onFrame = handleFrame;

    try {
      try {
        await dsh.sendPrompt(
          sessionId: sessionId,
          requestId: reqId,
          text: fullPrompt,
          mode: mode,
        );
        markLat('prompt_sent');
      } on DshRpcException catch (e) {
        if (e.code == 'session/not-found' || e.message.contains('session/not-found')) {
          if (identical(follow.onFrame, handleFrame)) {
            follow.onFrame = null;
          }
          releaseConversationSession(convId);
          sessionId = await _getOrCreateSession(convId: convId, novelId: novelId);
          await _ensureModelSelected(
            convId: convId,
            sessionId: sessionId,
            provider: target.$1,
            model: target.$2,
            thinkingIntensity: thinkingIntensity,
          );
          follow = _ensurePersistentFollow(sessionId);
          follow.onFrame = handleFrame;
          await dsh.sendPrompt(
            sessionId: sessionId,
            requestId: reqId,
            text: fullPrompt,
            mode: mode,
          );
          markLat('prompt_sent_retry');
        } else {
          rethrow;
        }
      }
      try {
        await for (final ev in streamSubController.stream.timeout(const Duration(seconds: 180))) {
          if (!loggedThinkStart && ev.kind == 'thinking_start') {
            loggedThinkStart = true;
            markLat('first_think_start');
          } else if (!loggedThinkDelta && ev.kind == 'thinking' && (ev.text?.isNotEmpty ?? false)) {
            loggedThinkDelta = true;
            markLat('first_think_delta');
          } else if (!loggedTextDelta && ev.kind == 'text' && (ev.text?.isNotEmpty ?? false)) {
            loggedTextDelta = true;
            markLat('first_text_delta');
          }
          yield ev;
          if (ev.kind == 'done') break;
        }
      } on TimeoutException {
        yield const DshTurnEvent(
          kind: 'error',
          text: '等待模型响应超时（180 秒无新输出），请检查网络或重试。',
        );
        yield const DshTurnEvent(kind: 'done');
      }
    } finally {
      if (identical(follow.onFrame, handleFrame)) {
        follow.onFrame = null;
      }
      await streamSubController.close();
    }
  }

  /// Extract error details from `turn/end`, `assistant/attempt`, or `agent/error` payloads.
  static String? extractTurnError(Map data) {
    final direct = (data['errorMessage'] as String?) ?? (data['message'] as String?);
    if (direct != null && direct.trim().isNotEmpty) return direct.trim();
    final err = data['error'];
    if (err is Map && err['message'] != null) {
      final msg = err['message'].toString().trim();
      if (msg.isNotEmpty) return msg;
    } else if (err != null && err.toString().trim().isNotEmpty) {
      return err.toString().trim();
    }
    final reason = data['reason'];
    if (reason is Map) {
      final rErr = reason['error'];
      if (rErr is Map && rErr['message'] != null) {
        final msg = rErr['message'].toString().trim();
        if (msg.isNotEmpty) return msg;
      } else if (rErr != null && rErr.toString().trim().isNotEmpty) {
        return rErr.toString().trim();
      }
      final rMsg = reason['message']?.toString().trim();
      if (rMsg != null && rMsg.isNotEmpty) return rMsg;
      if (reason['kind'] == 'error') return '模型请求异常 (${reason['code'] ?? 'error'})';
    }
    return null;
  }

  static String _extractToolResultOutput(Map data) {
    final msgMap = data['message'] is Map ? (data['message'] as Map) : data;
    final content = msgMap['content'] ?? data['result'] ?? data['output'];
    if (content is String) return content;
    if (content is List) {
      final buf = StringBuffer();
      for (final item in content) {
        if (item is Map && item['text'] != null) {
          if (buf.isNotEmpty) buf.writeln();
          buf.write(item['text'].toString());
        } else if (item != null) {
          if (buf.isNotEmpty) buf.writeln();
          buf.write(item is String ? item : jsonEncode(item));
        }
      }
      return buf.toString();
    }
    return content == null ? '' : jsonEncode(content);
  }

  /// Extract thinking, tool calls/results, and final text blocks from a committed `assistant/message`.
  static List<DshTurnEvent> extractEventsFromAssistantMessage(
    Map data, {
    String? stepId,
    bool skipTextIfStreamed = false,
  }) {
    final out = <DshTurnEvent>[];
    final msgMap = data['message'] is Map ? (data['message'] as Map) : data;
    final content = msgMap['content'] ?? data['content'];
    if (content is List) {
      for (final part in content) {
        if (part is! Map) continue;
        final pt = part['type'];
        if (pt == 'thinking' || pt == 'reasoning') {
          final txt = (part['thinking'] as String?) ?? (part['text'] as String?) ?? '';
          if (txt.isNotEmpty) {
            out.add(DshTurnEvent(
              kind: 'thinking',
              id: stepId,
              text: txt,
              replace: true,
            ));
          }
        } else if (pt == 'tool-call' || pt == 'tool_use') {
          final rawArgs = part['arguments'] ?? part['input'] ?? part['args'];
          final inputStr = rawArgs is String
              ? rawArgs
              : jsonEncode(rawArgs ?? const {});
          out.add(DshTurnEvent(
            kind: 'tool_start',
            id: (part['id'] as String?) ?? (part['toolCallId'] as String?),
            toolName: (part['name'] as String?) ?? (part['toolName'] as String?) ?? 'tool',
            toolInput: inputStr,
          ));
        } else if (pt == 'tool-result' || pt == 'tool_result') {
          final rawRes = part['result'] ?? part['output'] ?? part['content'];
          out.add(DshTurnEvent(
            kind: 'tool_done',
            id: (part['toolCallId'] as String?) ?? (part['id'] as String?),
            toolName: (part['name'] as String?) ?? (part['toolName'] as String?) ?? 'tool',
            toolOutput: rawRes == null ? '' : (rawRes is String ? rawRes : jsonEncode(rawRes)),
          ));
        } else if (pt == 'text' && !skipTextIfStreamed) {
          final txt = (part['text'] as String?) ?? '';
          if (txt.isNotEmpty) out.add(DshTurnEvent(kind: 'text', text: txt));
        }
      }
    }
    if (!out.any((e) => e.kind == 'text')) {
      final errMsg = (data['errorMessage'] as String?) ??
          (data['error'] is Map
              ? (data['error']['message'] as String?)
              : data['error']?.toString());
      if (errMsg != null && errMsg.trim().isNotEmpty) {
        out.add(DshTurnEvent(kind: 'error', text: '模型响应异常：${errMsg.trim()}'));
      }
    }
    return out;
  }

  /// Convert markdown response text from `dsh` into structured [AnswerBlock] cards.
  static List<AnswerBlock> markdownToAnswerBlocks(String markdown) {
    final blocks = <AnswerBlock>[];
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final paraBuf = <String>[];
    final listBuf = <String>[];
    final stepsBuf = <String>[];
    final stepNumsBuf = <int>[];
    final quoteBuf = <String>[];
    final codeBuf = <String>[];
    var inCode = false;
    String? codeLang;

    String normalizeInlineBreaks(String raw) =>
        raw.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');

    void flushPara() {
      if (paraBuf.isNotEmpty) {
        blocks.add(AnswerBlock.paragraph(normalizeInlineBreaks(paraBuf.join('\n')).trim()));
        paraBuf.clear();
      }
    }

    void flushList() {
      if (listBuf.isNotEmpty) {
        blocks.add(AnswerBlock.bullets(List.of(listBuf)));
        listBuf.clear();
      }
    }

    void flushSteps() {
      if (stepsBuf.isNotEmpty) {
        blocks.add(AnswerBlock.steps(
          List.of(stepsBuf),
          stepNumbers: List.of(stepNumsBuf),
        ));
        stepsBuf.clear();
        stepNumsBuf.clear();
      }
    }

    void flushQuote() {
      if (quoteBuf.isNotEmpty) {
        blocks.add(AnswerBlock.quote(normalizeInlineBreaks(quoteBuf.join('\n')).trim()));
        quoteBuf.clear();
      }
    }

    void flushCode() {
      blocks.add(AnswerBlock.code(
        codeBuf.join('\n').trimRight(),
        language: (codeLang != null && codeLang!.isNotEmpty) ? codeLang : null,
      ));
      codeBuf.clear();
      codeLang = null;
      inCode = false;
    }

    void flushTextGroups() {
      flushPara();
      flushList();
      flushSteps();
      flushQuote();
    }

    bool isTableSeparator(String line) {
      final t = line.trim();
      if (!t.contains('-')) return false;
      return RegExp(r'^\|?(\s*:?-{1,}:?\s*\|)+\s*:?-{1,}:?\s*\|?$').hasMatch(t) ||
          RegExp(r'^\|\s*:?-{1,}:?\s*\|$').hasMatch(t);
    }

    List<String> splitTableRow(String line) {
      var t = line.trim().replaceAll(r'\|', '\u0000');
      if (t.startsWith('|')) t = t.substring(1);
      if (t.endsWith('|')) t = t.substring(0, t.length - 1);
      return t
          .split('|')
          .map((c) => normalizeInlineBreaks(c.replaceAll('\u0000', '|')).trim())
          .toList();
    }

    final bulletRe = RegExp(r'^[-*+•]\s+(.*)$');
    final orderedRe = RegExp(r'^(\d+)[.)]\s+(.*)$');
    final headingRe = RegExp(r'^(#{1,6})\s+(.*)$');
    final dividerRe = RegExp(r'^([-*_])\1{2,}\s*$');

    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i];
      final trimmedRight = raw.trimRight();
      final trimmed = trimmedRight.trim();

      if (inCode) {
        if (trimmed.startsWith('```')) {
          flushCode();
        } else {
          codeBuf.add(raw);
        }
        continue;
      }

      if (trimmed.startsWith('```')) {
        flushTextGroups();
        inCode = true;
        codeLang = trimmed.substring(3).trim();
        continue;
      }

      if (trimmed.isEmpty) {
        flushPara();
        flushList();
        flushQuote();
        if (stepsBuf.isNotEmpty) {
          // Keep ordered steps contiguous if the next non-empty line continues numbering.
          var nextIdx = i + 1;
          while (nextIdx < lines.length && lines[nextIdx].trim().isEmpty) {
            nextIdx++;
          }
          if (nextIdx >= lines.length ||
              !orderedRe.hasMatch(lines[nextIdx].trim())) {
            flushSteps();
          }
        }
        continue;
      }

      if (dividerRe.hasMatch(trimmed)) {
        flushTextGroups();
        blocks.add(AnswerBlock.divider());
        continue;
      }

      // GFM Table: `| a | b |` followed by `| --- | --- |`
      if (trimmed.contains('|') &&
          i + 1 < lines.length &&
          isTableSeparator(lines[i + 1])) {
        flushTextGroups();
        final headers = splitTableRow(trimmed);
        final rows = <List<String>>[];
        i += 2;
        while (i < lines.length) {
          final rLine = lines[i].trim();
          if (rLine.isEmpty || !rLine.contains('|')) {
            i--;
            break;
          }
          final cells = splitTableRow(rLine);
          if (cells.length > headers.length) {
            while (headers.length < cells.length) {
              headers.add('');
            }
            for (final existing in rows) {
              while (existing.length < headers.length) {
                existing.add('');
              }
            }
          } else if (cells.length < headers.length) {
            while (cells.length < headers.length) {
              cells.add('');
            }
          }
          rows.add(cells);
          i++;
        }
        blocks.add(AnswerBlock.table(
          title: 'Markdown 表格',
          headers: headers,
          rows: rows,
        ));
        continue;
      }

      final hMatch = headingRe.firstMatch(trimmed);
      if (hMatch != null) {
        flushTextGroups();
        blocks.add(AnswerBlock.heading(
          hMatch.group(2)!.trim(),
          level: hMatch.group(1)!.length,
        ));
        continue;
      }

      if (trimmed.startsWith('>')) {
        flushPara();
        flushList();
        flushSteps();
        quoteBuf.add(trimmed.replaceFirst(RegExp(r'^>+\s?'), ''));
        continue;
      }

      final bMatch = bulletRe.firstMatch(trimmed);
      if (bMatch != null) {
        flushPara();
        flushSteps();
        flushQuote();
        listBuf.add(normalizeInlineBreaks(bMatch.group(1)!.trim()));
        continue;
      }

      final oMatch = orderedRe.firstMatch(trimmed);
      if (oMatch != null) {
        flushPara();
        flushList();
        flushQuote();
        final stepNum = int.tryParse(oMatch.group(1)!) ?? (stepsBuf.length + 1);
        stepsBuf.add(normalizeInlineBreaks(oMatch.group(2)!.trim()));
        stepNumsBuf.add(stepNum);
        continue;
      }

      flushList();
      flushSteps();
      flushQuote();
      paraBuf.add(trimmed);
    }

    if (inCode) {
      flushCode();
    }
    flushTextGroups();
    if (blocks.isEmpty && markdown.trim().isNotEmpty) {
      blocks.add(AnswerBlock.paragraph(markdown.trim()));
    }
    return blocks;
  }
}
