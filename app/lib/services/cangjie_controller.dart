import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/cangjie_models.dart';
import '../widgets/cangjie_icons.dart';
import 'dsh_client.dart';
import 'live_cangjie_gateway.dart';
import 'runtime_bridge.dart';

bool _isAndroidHost() {
  try {
    return Platform.isAndroid;
  } catch (_) {
    return false;
  }
}

class _NovelWorkspaceState {
  PlotPilotHeartbeat heartbeat = PlotPilotHeartbeat(
    state: EngineRunState.idle,
    stageLabel: '空闲',
    activeChapterNumber: 1,
    currentStepIndex: 0,
    totalSteps: 10,
    currentStepLabel: '等待从 PlotPilot 同步或启动推进',
    latestLog: '当前项目暂无运行日志。',
    dshCacheHitRate: 0.0,
    plotPilotCacheHitRate: 0.0,
    steps: const [],
  );
  final List<AgentInboxItem> inboxItems = [];
  final List<ChapterItem> chapters = [];
  int activeChapterIndex = 0;
  final List<CharacterProfile> characters = [];
  final List<WorldDimensionItem> worldDimensions = [];
  final List<StorylineBranch> storylines = [];
  final List<ForeshadowItem> foreshadows = [];
  final List<KnowledgeTriple> knowledgeTriples = [];
  final List<LogicBreakpointItem> logicBreakpoints = [];
  final List<SnapshotRecord> snapshots = [];
  DecisionLedgerSummary decisionLedger = const DecisionLedgerSummary(
    confirmedAnchors: [],
    activeIterations: [],
    rejectedOptions: [],
  );
  final List<String> autopilotLogs = [];
}

class _LiveSegmentState {
  final List<TraceEntry> traces = [];
  final Map<String, StringBuffer> stepThinkBufs = {};
  final Map<String, String> stepThinkExcerpts = {};
  final Set<String> dirtyThinkKeys = {};
  final Map<String, StringBuffer> toolInputBufs = {};
  final StringBuffer answerBuf = StringBuffer();
  List<AnswerBlock> fallbackBlocks = const [];
  bool needParagraphBreak = false;
  int lastParsedLen = -1;
  List<AnswerBlock> cachedBlocks = const [];
}

/// Central application controller driving conversations, streaming, drawers,
/// bottom sheets, per-novel isolation, and live PlotPilot/DSH integration.
class CangjieController extends ChangeNotifier {
  final LiveCangjieGateway? liveGateway;

  CangjieController({
    LiveCangjieGateway? liveGateway,
    bool? enableLiveRuntime,
  })  : liveGateway = liveGateway ??
            ((enableLiveRuntime ?? _isAndroidHost())
                ? LiveCangjieGateway()
                : null) {
    _seedInitialData();
    if (this.liveGateway != null) {
      this.liveGateway!.onSessionBound = _handleSessionBound;
    }
    _initControllerAsync();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  Future<void> _initControllerAsync() async {
    await _loadPersistedSettings();
    if (_disposed) return;
    await _loadPersistedNovels();
    if (_disposed) return;
    if (liveGateway != null) {
      unawaited(_bootLiveRuntime());
    }
  }

  // ===================================================================
  // Navigation & Drawer / Sheet / Modal UI State
  // ===================================================================
  bool leftDrawerOpen = false;
  bool rightDrawerOpen = false;
  bool novelModalOpen = false;
  bool attachMenuOpen = false;
  bool askCardVisible = false;

  // Bottom sheet stack: ['models'], ['models', 'config'], ['settings']
  bool sheetOpen = false;
  List<String> sheetStack = ['models'];
  String get sheetPage => sheetStack.isEmpty ? 'models' : sheetStack.last;

  // Toast
  String? toastMessage;
  Timer? _toastTimer;

  // Composer
  final List<RefAttachment> pendingRefs = [];
  String draftText = '';
  bool isSending = false;
  bool isVoiceListening = false;

  // Ask card & dock height state
  bool askCardCollapsed = false;
  double composerDockHeight = 126.0;
  int contentRevision = 0;
  String? committingPlanId;
  List<AskQuestionItem> askQuestions = [];
  int askIndex = 0;

  void dismissKeyboardFocus() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void updateComposerDockHeight(double height) {
    if ((height - composerDockHeight).abs() < 1.0) return;
    composerDockHeight = height;
    notifyListeners();
  }

  void toggleAskCardCollapsed() {
    askCardCollapsed = !askCardCollapsed;
    dismissKeyboardFocus();
    notifyListeners();
  }

  // ===================================================================
  // Projects, Conversations & Strict Per-Novel Workspaces
  // ===================================================================
  final List<NovelProject> novels = [];
  final Map<String, _NovelWorkspaceState> _workspaces = {};
  String activeNovelId = 'default';
  String activeConvId = 'c_default';
  int _convSwapDir = 1;
  int get convSwapDir => _convSwapDir;

  // Providers & Real Connected Models
  final List<ProviderConfig> providers = [];
  final RoleModelRouting routing = RoleModelRouting();

  // Streaming & live runtime control
  int _streamToken = 0;
  Timer? _streamFlushTimer;
  Timer? _runtimePollTimer;
  Timer? _settingsSyncDebounce;
  bool _isPolling = false;
  int _refreshSeq = 0;
  final Set<String> _committingPlanIds = {};
  final Set<String> _openTraceKeys = {};
  StreamSubscription<({String eventId, List<AskQuestionItem> questions})>?
      _askSub;
  StreamSubscription<String>? _askCancelSub;
  StreamSubscription<Map<String, dynamic>>? _autopilotSseSub;
  String? _activeAskEventId;
  String? activeAskConvId;
  String? _sseNovelId;
  int _idSeq = 0;

  RuntimeStatus runtimeStatus = RuntimeStatus.unavailable();
  List<String> runtimeLogs = const [];
  bool? batteryOptimizationIgnored;
  bool _initialBackendSyncDone = false;

  _NovelWorkspaceState _workspaceFor(String novelId) =>
      _workspaces.putIfAbsent(novelId, _NovelWorkspaceState.new);

  _NovelWorkspaceState get _ws => _workspaceFor(activeNovelId);

  PlotPilotHeartbeat get heartbeat => _ws.heartbeat;
  List<AgentInboxItem> get inboxItems => _ws.inboxItems;
  List<ChapterItem> get chapters => _ws.chapters;
  int get activeChapterIndex => _ws.activeChapterIndex;
  List<CharacterProfile> get characters => _ws.characters;
  List<WorldDimensionItem> get worldDimensions => _ws.worldDimensions;
  List<StorylineBranch> get storylines => _ws.storylines;
  List<ForeshadowItem> get foreshadows => _ws.foreshadows;
  List<KnowledgeTriple> get knowledgeTriples => _ws.knowledgeTriples;
  List<LogicBreakpointItem> get logicBreakpoints => _ws.logicBreakpoints;
  List<SnapshotRecord> get snapshots => _ws.snapshots;
  DecisionLedgerSummary get decisionLedger => _ws.decisionLedger;
  List<String> get autopilotLogs => _ws.autopilotLogs;

  String get runtimeStatusSummary {
    final modeLabel = runtimeStatus.launchMode == 'tawcroot' ? 'tawcroot' : 'PRoot';
    if (runtimeStatus.ready) return '$modeLabel 双核就绪 · :8005 / :3080';
    if (runtimeStatus.phase == 'error') return '$modeLabel 异常 · 点击查看日志';
    return runtimeStatus.message.isNotEmpty
        ? runtimeStatus.message
        : '$modeLabel 准备中…';
  }

  NovelProject get activeNovel => novels.firstWhere(
        (n) => n.id == activeNovelId,
        orElse: () => novels.first,
      );

  ConversationThread get activeConversation {
    for (final n in novels) {
      for (final c in n.conversations) {
        if (c.id == activeConvId) return c;
      }
    }
    return novels.first.conversations.first;
  }

  ChapterItem? get activeChapter {
    final list = _ws.chapters;
    if (list.isEmpty) return null;
    final idx = _ws.activeChapterIndex.clamp(0, list.length - 1);
    return list[idx];
  }

  List<AgentInboxItem> get pendingInbox =>
      inboxItems.where((i) => !i.resolved).toList();

  List<ProviderConfig> get connectedProviders =>
      providers.where((p) => p.isConnected).toList();

  /// Only returns real models from providers that have a configured API key.
  List<ModelOption> get availableModelOptions {
    final options = <ModelOption>[];
    final seen = <String>{};
    for (final p in connectedProviders) {
      for (final m in p.models) {
        final id = m.id.trim();
        if (id.isEmpty) continue;
        final dedupKey = '${p.id}::$id';
        if (!seen.add(dedupKey)) continue;
        options.add(
          ModelOption(
            name: id,
            ratio: m.contextWindow.trim().isNotEmpty
                ? '${p.name} · ${m.contextWindow.trim()}'
                : p.name,
            iconKey: resolveProviderIconKey(
              providerId: p.id,
              providerName: p.name,
              protocol: p.protocol,
              baseUrl: p.baseUrl,
              modelId: id,
            ),
            providerId: p.id,
            providerName: p.name,
          ),
        );
      }
    }
    return options;
  }

  List<String> get allSelectableModelNames {
    final names = <String>{
      for (final m in availableModelOptions) m.name,
    };
    return names.toList();
  }

  String get activeChatModelIconKey {
    final current = routing.chatModel.trim();
    if (current.isEmpty) return 'model_empty';
    for (final m in availableModelOptions) {
      if (m.name == current) return m.iconKey;
    }
    return resolveProviderIconKey(modelId: current);
  }

  void _reconcileRoutingWithConnectedModels() {
    final names = allSelectableModelNames;
    if (names.isEmpty) {
      routing.chatModel = '';
      routing.writerModel = '';
      routing.auxModel = '';
      return;
    }
    if (!names.contains(routing.chatModel)) {
      routing.chatModel = names.first;
    }
    if (!names.contains(routing.writerModel)) {
      routing.writerModel = names.first;
    }
    // auxModel == '' means inheriting the active conversation model by default.
    if (routing.auxModel.trim().isNotEmpty && !names.contains(routing.auxModel)) {
      routing.auxModel = '';
    }
  }

  PlanCardAttachment? get latestPlanCard {
    for (var i = activeConversation.messages.length - 1; i >= 0; i--) {
      final pc = activeConversation.messages[i].planCard;
      if (pc != null) return pc;
    }
    final n = activeNovel;
    for (final c in n.conversations) {
      if (c.id == activeConvId) continue;
      for (var i = c.messages.length - 1; i >= 0; i--) {
        final pc = c.messages[i].planCard;
        if (pc != null) return pc;
      }
    }
    return null;
  }

  PlanCardAttachment? findPlanCardById(String planId) {
    for (final n in novels) {
      for (final c in n.conversations) {
        for (var i = c.messages.length - 1; i >= 0; i--) {
          final pc = c.messages[i].planCard;
          if (pc != null && pc.planId == planId) return pc;
        }
      }
    }
    return null;
  }

  Future<void> commitPlanCard(PlanCardAttachment card) async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪，请等待 PRoot 启动后再试');
      return;
    }
    if (card.committed || _committingPlanIds.contains(card.planId)) return;
    _committingPlanIds.add(card.planId);
    committingPlanId = card.planId;
    notifyListeners();
    try {
      final res = await lg.plotpilot.commitBlueprintPlan(
        card.draftJson,
        autoApprove: !routing.preWriteReviewGate,
      );
      card.committed = true;
      card.committedAt = DateTime.now().toIso8601String();
      card.preSnapshotId = res['pre_snapshot_id']?.toString();

      // Keep local NovelProject title/genre aligned with committed blueprint meta
      final meta = (card.draftJson['novel_meta'] as Map?)?.cast<String, dynamic>();
      final nIdx = novels.indexWhere((n) => n.id == card.novelId);
      if (nIdx >= 0 && meta != null) {
        final old = novels[nIdx];
        final newTitle = (meta['title'] as String?)?.trim() ?? '';
        final newGenre = (meta['genre'] as String?)?.trim() ?? '';
        if (newTitle.isNotEmpty || newGenre.isNotEmpty) {
          novels[nIdx] = NovelProject(
            id: old.id,
            title: newTitle.isNotEmpty ? newTitle : old.title,
            subtitle: newGenre.isNotEmpty ? newGenre : old.subtitle,
            genre: newGenre.isNotEmpty ? newGenre : old.genre,
            gradientStart: old.gradientStart,
            gradientEnd: old.gradientEnd,
            expanded: old.expanded,
            conversations: old.conversations,
          );
        }
      }

      unawaited(_persistNovels());
      if (card.novelId == activeNovelId) {
        await _refreshPlotPilotState();
      }
      showToast('蓝图终稿已写入 PlotPilot（含自动快照）');
    } catch (e) {
      showToast('蓝图入库失败：$e');
    } finally {
      _committingPlanIds.remove(card.planId);
      committingPlanId = _committingPlanIds.isEmpty ? null : _committingPlanIds.last;
      notifyListeners();
    }
  }

  // ===================================================================
  // Toast & UI Overlays
  // ===================================================================
  void showToast(String text) {
    toastMessage = text;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1700), () {
      toastMessage = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void openLeftDrawer() {
    dismissKeyboardFocus();
    closeSheet();
    attachMenuOpen = false;
    rightDrawerOpen = false;
    leftDrawerOpen = true;
    notifyListeners();
  }

  void openRightDrawer() {
    dismissKeyboardFocus();
    closeSheet();
    attachMenuOpen = false;
    leftDrawerOpen = false;
    rightDrawerOpen = true;
    notifyListeners();
    if (liveGateway != null && runtimeStatus.plotpilotReady) {
      unawaited(_refreshPlotPilotState());
      if (heartbeat.state == EngineRunState.running) {
        _subscribeAutopilotSse();
      }
    }
  }

  void closeDrawers() {
    if (!leftDrawerOpen && !rightDrawerOpen) return;
    leftDrawerOpen = false;
    rightDrawerOpen = false;
    notifyListeners();
  }

  void toggleAttachMenu() {
    dismissKeyboardFocus();
    attachMenuOpen = !attachMenuOpen;
    notifyListeners();
  }

  void closeAttachMenu() {
    if (!attachMenuOpen) return;
    attachMenuOpen = false;
    notifyListeners();
  }

  void openNovelModal() {
    dismissKeyboardFocus();
    novelModalOpen = true;
    notifyListeners();
  }

  void closeNovelModal() {
    if (!novelModalOpen) return;
    dismissKeyboardFocus();
    novelModalOpen = false;
    notifyListeners();
  }

  void openSheet([String page = 'models']) {
    dismissKeyboardFocus();
    closeDrawers();
    attachMenuOpen = false;
    sheetStack = [page];
    sheetOpen = true;
    notifyListeners();
  }

  void pushSheetPage(String page) {
    dismissKeyboardFocus();
    if (sheetStack.isNotEmpty && sheetStack.last == page) return;
    sheetStack = [...sheetStack, page];
    notifyListeners();
  }

  void popSheetPage() {
    dismissKeyboardFocus();
    if (sheetStack.length <= 1) return;
    sheetStack = sheetStack.sublist(0, sheetStack.length - 1);
    notifyListeners();
  }

  void closeSheet() {
    dismissKeyboardFocus();
    if (!sheetOpen) return;
    sheetOpen = false;
    notifyListeners();
  }

  // ===================================================================
  // Novels & Conversations (Strict Per-Novel Isolation)
  // ===================================================================
  void toggleNovelExpanded(String novelId) {
    final idx = novels.indexWhere((n) => n.id == novelId);
    if (idx == -1) return;
    novels[idx].expanded = !novels[idx].expanded;
    unawaited(_persistNovels());
    notifyListeners();
  }

  void _dismissAskStateForSwitch() {
    askCardVisible = false;
    askCardCollapsed = false;
    activeAskConvId = null;
    final pendingEventId = _activeAskEventId;
    _activeAskEventId = null;
    if (pendingEventId != null && liveGateway != null) {
      unawaited(liveGateway!.cancelAskEvent(pendingEventId));
    }
  }

  void _cancelSseIfDifferentNovel(String nextNovelId) {
    if (_sseNovelId != null && _sseNovelId != nextNovelId) {
      _autopilotSseSub?.cancel();
      _autopilotSseSub = null;
      _sseNovelId = null;
    }
  }

  void selectConversation(String convId, {int dir = 1}) {
    _cancelActiveStream();
    if (activeConvId != convId) _dismissAskStateForSwitch();
    final prevNovelId = activeNovelId;
    _convSwapDir = dir;
    activeConvId = convId;
    for (final n in novels) {
      if (n.conversations.any((c) => c.id == convId)) {
        activeNovelId = n.id;
        break;
      }
    }
    _workspaceFor(activeNovelId);
    leftDrawerOpen = false;
    rightDrawerOpen = false;
    contentRevision++;
    unawaited(_persistNovels());
    notifyListeners();
    unawaited(_warmupActiveSession());
    if (prevNovelId != activeNovelId &&
        liveGateway != null &&
        runtimeStatus.plotpilotReady) {
      _cancelSseIfDifferentNovel(activeNovelId);
      unawaited(_refreshPlotPilotState());
    }
  }

  void createNewConversation({String? novelId}) {
    _cancelActiveStream();
    _dismissAskStateForSwitch();
    final prevNovelId = activeNovelId;
    final targetNovel = novelId != null
        ? novels.firstWhere((n) => n.id == novelId, orElse: () => activeNovel)
        : activeNovel;
    targetNovel.expanded = true;
    final cid = 'c_${DateTime.now().millisecondsSinceEpoch}_${++_idSeq}';
    final conv = ConversationThread(
      id: cid,
      novelId: targetNovel.id,
      title: '新对话',
      messages: [],
    );
    targetNovel.conversations.insert(0, conv);
    activeNovelId = targetNovel.id;
    activeConvId = cid;
    _workspaceFor(activeNovelId);
    _convSwapDir = 1;
    leftDrawerOpen = false;
    rightDrawerOpen = false;
    contentRevision++;
    unawaited(_persistNovels());
    notifyListeners();
    unawaited(_warmupActiveSession());
    if (prevNovelId != activeNovelId &&
        liveGateway != null &&
        runtimeStatus.plotpilotReady) {
      _cancelSseIfDifferentNovel(activeNovelId);
      unawaited(_refreshPlotPilotState());
    }
    showToast('已新建对话');
  }

  void createNovel(String title) {
    final clean = title.trim();
    if (clean.isEmpty) return;
    _cancelActiveStream();
    _dismissAskStateForSwitch();
    final now = DateTime.now().millisecondsSinceEpoch;
    final seq = ++_idSeq;
    final pid = 'p_${now}_$seq';
    final cid = 'c_${now}_$seq';

    if (novels.length == 1 &&
        novels.first.id == 'default' &&
        novels.first.conversations.every((c) => c.messages.isEmpty)) {
      novels.clear();
      _workspaces.remove('default');
    }

    final palette = [
      (const Color(0xFF3F4B5E), const Color(0xFF1A2029)),
      (const Color(0xFF577379), const Color(0xFF243134)),
      (const Color(0xFF8D7A5F), const Color(0xFF4A3C2B)),
      (const Color(0xFF6B5B73), const Color(0xFF28202D)),
    ];
    final colors = palette[novels.length % palette.length];
    final proj = NovelProject(
      id: pid,
      title: clean,
      subtitle: '设定筹备中',
      genre: clean.contains('洪荒') ? '洪荒神话' : '网文连载',
      gradientStart: colors.$1,
      gradientEnd: colors.$2,
      expanded: true,
      conversations: [
        ConversationThread(id: cid, novelId: pid, title: '新对话'),
      ],
    );
    novels.insert(0, proj);
    _workspaces[pid] = _NovelWorkspaceState();
    _cancelSseIfDifferentNovel(pid);
    activeNovelId = pid;
    activeConvId = cid;
    novelModalOpen = false;
    leftDrawerOpen = false;
    _convSwapDir = 1;
    contentRevision++;
    unawaited(_persistNovels());
    notifyListeners();
    unawaited(_warmupActiveSession());
    final lg = liveGateway;
    if (lg != null && runtimeStatus.plotpilotReady) {
      unawaited(() async {
        try {
          await lg.ensureNovelExists(proj);
          await _refreshPlotPilotState();
        } catch (_) {}
      }());
    }
    showToast('已创建《$clean》');
  }

  Future<void> deleteNovel(String novelId) async {
    final idx = novels.indexWhere((n) => n.id == novelId);
    if (idx < 0) return;
    final target = novels[idx];
    final deletingActive = activeNovelId == novelId;
    if (deletingActive) {
      _cancelActiveStream();
      _dismissAskStateForSwitch();
      _cancelSseIfDifferentNovel('__deleting__');
    }
    final lg = liveGateway;
    if (lg != null) {
      for (final conv in target.conversations) {
        lg.releaseConversationSession(conv.id);
      }
      if (runtimeStatus.plotpilotReady) {
        try {
          await lg.deleteNovel(novelId);
        } catch (_) {
          // Best-effort remote cleanup if novel wasn't yet committed to PlotPilot
        }
      }
    }
    novels.removeAt(idx);
    _workspaces.remove(novelId);
    if (novels.isEmpty) {
      novels.add(NovelProject(
        id: 'default',
        title: '未命名小说',
        subtitle: '设定筹备中',
        genre: '网文连载',
        gradientStart: const Color(0xFF3F4B5E),
        gradientEnd: const Color(0xFF1A2029),
        expanded: true,
        conversations: [
          ConversationThread(id: 'c_default', novelId: 'default', title: '新对话'),
        ],
      ));
      _workspaces['default'] = _NovelWorkspaceState();
    }
    if (deletingActive || !novels.any((n) => n.id == activeNovelId)) {
      activeNovelId = novels.first.id;
      activeConvId = novels.first.conversations.first.id;
      contentRevision++;
      unawaited(_refreshPlotPilotState());
    }
    await _persistNovels();
    showToast('已删除小说「${target.title}」');
    notifyListeners();
  }

  Future<void> deleteConversation(String novelId, String convId) async {
    final projIdx = novels.indexWhere((n) => n.id == novelId);
    if (projIdx < 0) return;
    final proj = novels[projIdx];
    final cIdx = proj.conversations.indexWhere((cv) => cv.id == convId);
    if (cIdx < 0) return;
    final deletingActive = activeConvId == convId;
    if (deletingActive) {
      _cancelActiveStream();
      _dismissAskStateForSwitch();
    }
    liveGateway?.releaseConversationSession(convId);
    proj.conversations.removeAt(cIdx);
    if (proj.conversations.isEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final cid = 'c_${now}_${++_idSeq}';
      proj.conversations.add(ConversationThread(id: cid, novelId: novelId, title: '新对话'));
    }
    if (deletingActive) {
      activeNovelId = novelId;
      activeConvId = proj.conversations.first.id;
      contentRevision++;
    }
    await _persistNovels();
    showToast('已删除对话');
    notifyListeners();
  }

  // ===================================================================
  // References & Ask Card
  // ===================================================================
  void addReference(RefAttachment ref, {bool closeRight = true}) {
    final exists = pendingRefs.any((r) => r.id == ref.id);
    if (!exists) {
      pendingRefs.add(ref);
    }
    if (closeRight) {
      rightDrawerOpen = false;
      leftDrawerOpen = false;
    }
    notifyListeners();
    showToast('已引用：${ref.label}');
  }

  void removeReference(String refId) {
    pendingRefs.removeWhere((r) => r.id == refId);
    notifyListeners();
  }

  void openAskCard(List<AskQuestionItem> items) {
    dismissKeyboardFocus();
    final prevEventId = _activeAskEventId;
    _activeAskEventId = null;
    if (prevEventId != null && liveGateway != null) {
      unawaited(liveGateway!.cancelAskEvent(prevEventId));
    }
    activeAskConvId = activeConvId;
    askQuestions = items;
    askIndex = 0;
    askCardVisible = true;
    askCardCollapsed = false;
    notifyListeners();
  }

  void closeAskCard() {
    dismissKeyboardFocus();
    askCardVisible = false;
    askCardCollapsed = false;
    activeAskConvId = null;
    final pendingEventId = _activeAskEventId;
    _activeAskEventId = null;
    notifyListeners();
    if (pendingEventId != null && liveGateway != null) {
      unawaited(liveGateway!.cancelAskEvent(pendingEventId));
    }
  }

  Future<void> cancelActiveTurn() async {
    final conv = activeConversation;
    final convId = activeConvId;
    final wasActive = isSending ||
        (conv.messages.isNotEmpty && conv.messages.last.isTyping) ||
        askCardVisible;
    if (!wasActive) return;

    _cancelActiveStream();
    final evId = _activeAskEventId;
    _activeAskEventId = null;
    askCardVisible = false;
    askCardCollapsed = false;
    activeAskConvId = null;
    if (evId != null && liveGateway != null) {
      unawaited(liveGateway!.cancelAskEvent(evId));
    }
    if (conv.messages.isNotEmpty &&
        conv.messages.last.role == MessageRole.assistant) {
      final last = conv.messages.last;
      TraceEntry finishTrace(TraceEntry t) => TraceEntry(
            id: t.id,
            kind: t.kind,
            title: t.title,
            excerpt: t.excerpt,
            thinkContent: t.thinkContent,
            toolInput: t.toolInput,
            toolOutput: (t.kind == TraceKind.tool && t.toolOutput == null)
                ? '已中断'
                : t.toolOutput,
            completedTasks: t.completedTasks,
            isOpen: t.isOpen,
            isStreaming: false,
          );

      final sourceSegs = last.effectiveSegments;
      final finishedSegs = <ChatSegment>[];
      for (var i = 0; i < sourceSegs.length; i++) {
        final s = sourceSegs[i];
        final sTraces = s.traces.map(finishTrace).toList();
        final sBlocks = List<AnswerBlock>.from(s.blocks);
        if (i == sourceSegs.length - 1) {
          if (sBlocks.isEmpty && sTraces.isEmpty) {
            sBlocks.add(AnswerBlock.paragraph('已手动中断本轮生成。'));
          } else {
            sBlocks.add(AnswerBlock.tail('（已手动中断当前生成）'));
          }
        }
        finishedSegs.add(ChatSegment(traces: sTraces, blocks: sBlocks));
      }
      if (finishedSegs.isEmpty) {
        finishedSegs.add(ChatSegment(
          blocks: [AnswerBlock.paragraph('已手动中断本轮生成。')],
        ));
      }
      final flatTraces = [for (final s in finishedSegs) ...s.traces];
      final flatBlocks = [for (final s in finishedSegs) ...s.blocks];
      conv.messages[conv.messages.length - 1] = ChatMessage(
        id: last.id,
        requestId: last.requestId,
        role: MessageRole.assistant,
        traces: flatTraces,
        blocks: flatBlocks,
        segments: finishedSegs,
        planCard: last.planCard,
        isTyping: false,
        streamedChars: 999999,
      );
      contentRevision++;
    }
    unawaited(_persistNovels());
    notifyListeners();
    if (liveGateway != null) {
      await liveGateway!.cancelConversationPrompt(convId);
    }
    showToast('已停止当前生成');
  }

  void goAskQuestion(int delta) {
    final next = askIndex + delta;
    if (next < 0 || next >= askQuestions.length) return;
    askIndex = next;
    notifyListeners();
  }

  void selectAskOption(int qIdx, String key) {
    if (qIdx < 0 || qIdx >= askQuestions.length) return;
    askQuestions[qIdx].selectedKey = key;
    notifyListeners();
  }

  void updateAskOtherText(int qIdx, String text) {
    if (qIdx < 0 || qIdx >= askQuestions.length) return;
    askQuestions[qIdx].otherText = text;
    if (text.isNotEmpty) {
      askQuestions[qIdx].selectedKey = 'OTHER';
    }
    notifyListeners();
  }

  void submitAskAnswers({bool skipAll = false}) {
    dismissKeyboardFocus();
    if (skipAll) {
      for (final q in askQuestions) {
        q.selectedKey = null;
        q.otherText = '';
      }
    }
    final answeredCount = askQuestions.where((q) => q.selectedKey != null).length;
    final snapshotQuestions = List<AskQuestionItem>.of(askQuestions);
    final pendingEventId = _activeAskEventId;
    final askConvSnapshot = activeAskConvId;
    askCardVisible = false;
    askCardCollapsed = false;
    activeAskConvId = null;
    _activeAskEventId = null;
    notifyListeners();
    if (pendingEventId != null && liveGateway != null) {
      showToast(
        answeredCount > 0 ? '已提交 $answeredCount 个回答' : '已跳过全部提问，继续执行',
      );
      unawaited(() async {
        try {
          await liveGateway!.answerAskEvent(
            eventId: pendingEventId,
            answered: snapshotQuestions,
          );
        } catch (e) {
          if (_disposed) return;
          _activeAskEventId = pendingEventId;
          activeAskConvId = askConvSnapshot ?? activeConvId;
          askQuestions = snapshotQuestions;
          askCardVisible = true;
          askCardCollapsed = false;
          showToast('提交回答失败：$e');
          notifyListeners();
        }
      }());
      return;
    }
    showToast(
      answeredCount > 0 ? '已提交 $answeredCount 个回答' : '已跳过全部提问，继续执行',
    );
    final answered = askQuestions.where((q) => q.selectedKey != null).toList();
    if (answered.isNotEmpty) {
      final summary = answered.map((q) {
        if (q.selectedKey == 'OTHER') {
          return '「${q.prompt}」→ ${q.otherText.trim().isEmpty ? "自定义补充" : q.otherText.trim()}';
        }
        final opt = q.options.firstWhere(
          (o) => o.key == q.selectedKey,
          orElse: () => MapEntry(q.selectedKey!, ''),
        );
        return '「${q.prompt}」→ ${opt.key}. ${opt.value}';
      }).join('\n');
      sendMessage('已拍板确认：\n$summary');
    }
  }

  // ===================================================================
  // Live Chat Send & Streaming (Zero Fake Replies)
  // ===================================================================
  void updateDraft(String text) {
    draftText = text;
    notifyListeners();
  }

  Future<void> toggleVoiceListening() async {
    final lg = liveGateway;
    if (lg == null) {
      showToast('当前环境未连接 Android 语音识别服务');
      return;
    }
    if (isVoiceListening) {
      isVoiceListening = false;
      notifyListeners();
      return;
    }
    isVoiceListening = true;
    notifyListeners();
    try {
      final recognized = await lg.recognizeSpeech();
      isVoiceListening = false;
      if (recognized != null && recognized.isNotEmpty) {
        draftText = draftText.trim().isEmpty
            ? recognized
            : '${draftText.trim()} $recognized';
        showToast('已识别语音并填入输入框');
      } else {
        showToast('未检测到有效语音');
      }
    } catch (_) {
      isVoiceListening = false;
      showToast('语音识别不可用，请使用系统输入法语音输入');
    }
    notifyListeners();
  }

  void _handleSessionBound(String convId, String sessionId) {
    var updated = false;
    for (final n in novels) {
      for (final c in n.conversations) {
        if (c.id == convId) {
          if (c.dshSessionId != sessionId) {
            c.dshSessionId = sessionId;
            updated = true;
          }
          break;
        }
      }
    }
    if (updated) {
      unawaited(_persistNovels());
    }
  }

  void _cancelActiveStream() {
    _streamToken++;
    _streamFlushTimer?.cancel();
    _streamFlushTimer = null;
    isSending = false;
  }

  Future<void> sendMessage([String? explicitText]) async {
    final text = (explicitText ?? draftText).trim();
    if ((text.isEmpty && pendingRefs.isEmpty) || isSending) return;

    final conv = activeConversation;
    if (conv.messages.isEmpty && conv.title == '新对话' && text.isNotEmpty) {
      final chars = text.characters;
      conv.title = chars.length > 16 ? '${chars.take(16)}…' : text;
    }

    final reqId = DshClient.generateRequestId();
    final refsSnapshot = List<RefAttachment>.from(pendingRefs);
    final userMsg = ChatMessage(
      id: 'u_${DateTime.now().millisecondsSinceEpoch}_${++_idSeq}',
      requestId: reqId,
      role: MessageRole.user,
      plainText: text.isEmpty ? '请帮我处理引用的内容' : text,
      attachments: refsSnapshot,
    );
    conv.messages.add(userMsg);
    pendingRefs.clear();
    if (explicitText == null) draftText = '';
    isSending = true;
    contentRevision++;
    unawaited(_persistNovels());
    notifyListeners();

    final token = ++_streamToken;
    if (liveGateway != null) {
      await _sendViaLiveGateway(token, conv, text, refsSnapshot, reqId);
      return;
    }

    conv.messages.add(
      ChatMessage(
        id: 'a_${DateTime.now().millisecondsSinceEpoch}',
        role: MessageRole.assistant,
        blocks: [
          AnswerBlock.paragraph('当前未连接本地 Android PRoot / dsh 运行时，无法向真实模型发起对话。'),
        ],
        isTyping: false,
        streamedChars: 999999,
      ),
    );
    isSending = false;
    unawaited(_persistNovels());
    notifyListeners();
  }

  Future<void> _sendViaLiveGateway(
    int token,
    ConversationThread conv,
    String text,
    List<RefAttachment> refs,
    String requestId,
  ) async {
    final lg = liveGateway!;
    final aiId = 'a_${DateTime.now().millisecondsSinceEpoch}_${++_idSeq}';
    final segments = <_LiveSegmentState>[_LiveSegmentState()];
    final askToolIds = <String>{};
    var activeStepId = 'step_1';
    var streamDirty = false;
    PlanCardAttachment? currentPlanCard;

    final aiMsg = ChatMessage(
      id: aiId,
      role: MessageRole.assistant,
      isTyping: true,
      streamedChars: 999999,
    );
    conv.messages.add(aiMsg);
    contentRevision++;
    notifyListeners();

    bool isAskToolName(String? name) {
      final lower = (name ?? '').trim().toLowerCase();
      return lower == 'ask_user_question' || lower == 'askuserquestion';
    }

    void stopTraces(_LiveSegmentState seg, {bool thinkingOnly = false}) {
      for (var i = 0; i < seg.traces.length; i++) {
        final t = seg.traces[i];
        if (!t.isStreaming) continue;
        if (thinkingOnly && t.kind != TraceKind.thinking) continue;
        final doneExcerpt = (t.kind == TraceKind.thinking &&
                t.excerpt == '开始推演…' &&
                (t.thinkContent ?? '').trim().isEmpty)
            ? '已完成思考'
            : t.excerpt;
        seg.traces[i] = TraceEntry(
          id: t.id,
          kind: t.kind,
          title: t.title,
          excerpt: doneExcerpt,
          thinkContent: t.thinkContent,
          toolInput: t.toolInput,
          toolOutput: t.toolOutput,
          completedTasks: t.completedTasks,
          isOpen: _openTraceKeys.contains('$aiId::${t.id}'),
          isStreaming: false,
        );
      }
    }

    void stopAllSegmentsTraces() {
      for (final seg in segments) {
        stopTraces(seg);
      }
    }

    void flushAiMessageNow({required bool typing}) {
      _streamFlushTimer?.cancel();
      _streamFlushTimer = null;
      streamDirty = false;
      if (!typing) stopAllSegmentsTraces();

      final builtSegments = <ChatSegment>[];
      final flatTraces = <TraceEntry>[];
      final flatBlocks = <AnswerBlock>[];
      for (final seg in segments) {
        List<AnswerBlock> blocks;
        if (seg.answerBuf.isNotEmpty) {
          if (seg.answerBuf.length != seg.lastParsedLen) {
            seg.cachedBlocks = LiveCangjieGateway.markdownToAnswerBlocks(
              seg.answerBuf.toString(),
            );
            seg.lastParsedLen = seg.answerBuf.length;
          }
          blocks = seg.fallbackBlocks.isEmpty
              ? seg.cachedBlocks
              : [...seg.cachedBlocks, ...seg.fallbackBlocks];
        } else {
          blocks = seg.fallbackBlocks;
        }
        if (seg.traces.isEmpty && blocks.isEmpty) continue;
        // 仅在 flush 时对脏思考缓冲区执行一次 toString()，避免流式长思考 O(N^2) 拷贝
        if (seg.dirtyThinkKeys.isNotEmpty) {
          for (var i = 0; i < seg.traces.length; i++) {
            final t = seg.traces[i];
            if (seg.dirtyThinkKeys.contains(t.id)) {
              final buf = seg.stepThinkBufs[t.id];
              final full = buf?.toString() ?? t.thinkContent ?? '';
              final excerpt = seg.stepThinkExcerpts[t.id] ?? t.excerpt;
              seg.traces[i] = TraceEntry(
                id: t.id,
                kind: t.kind,
                title: t.title,
                excerpt: excerpt,
                thinkContent: full,
                toolInput: t.toolInput,
                toolOutput: t.toolOutput,
                completedTasks: t.completedTasks,
                isOpen: _openTraceKeys.contains('$aiId::${t.id}'),
                isStreaming: t.isStreaming,
              );
            }
          }
          seg.dirtyThinkKeys.clear();
        }
        for (final t in seg.traces) {
          t.isOpen = _openTraceKeys.contains('$aiId::${t.id}');
        }
        builtSegments.add(ChatSegment(
          traces: List<TraceEntry>.from(seg.traces),
          blocks: blocks,
        ));
        flatTraces.addAll(seg.traces);
        flatBlocks.addAll(blocks);
      }

      final idx = conv.messages.indexWhere((m) => m.id == aiId);
      if (idx == -1) return;
      conv.messages[idx] = ChatMessage(
        id: aiId,
        role: MessageRole.assistant,
        traces: flatTraces,
        blocks: flatBlocks,
        segments: builtSegments,
        planCard: currentPlanCard,
        isTyping: typing,
        streamedChars: 999999,
      );
      contentRevision++;
      notifyListeners();
    }

    final wsRe = RegExp(r'\s+');

    String compactExcerpt(String raw) {
      final head = raw.length > 220 ? raw.substring(0, 220) : raw;
      final single = head.replaceAll(wsRe, ' ').trim();
      return single.length > 52 ? '${single.substring(0, 52)}…' : single;
    }

    int flushIntervalMs() {
      var maxThinkLen = 0;
      for (final seg in segments) {
        for (final buf in seg.stepThinkBufs.values) {
          if (buf.length > maxThinkLen) maxThinkLen = buf.length;
        }
      }
      if (maxThinkLen > 10000) return 160;
      if (maxThinkLen > 2000) return 100;
      return 36;
    }

    void rebuildAiMessage({required bool typing, bool immediate = false}) {
      if (!typing || immediate) {
        flushAiMessageNow(typing: typing);
        return;
      }
      streamDirty = true;
      _streamFlushTimer ??= Timer(Duration(milliseconds: flushIntervalMs()), () {
        _streamFlushTimer = null;
        if (streamDirty && token == _streamToken) {
          flushAiMessageNow(typing: true);
        }
      });
    }

    try {
      final convNovel = novels.where((n) => n.id == conv.novelId).firstOrNull;
      await for (final ev in lg.sendChatPrompt(
        convId: conv.id,
        novelId: conv.novelId,
        novelTitle: convNovel?.title,
        promptText: text.isEmpty ? '请帮我处理引用的内容' : text,
        refs: refs,
        providers: providers,
        selectedModel: routing.chatModel,
        thinkingIntensity: routing.thinkingIntensity,
        fullRouting: routing,
        requestId: requestId,
      )) {
        if (token != _streamToken) break;
        final seg = segments.last;
        switch (ev.kind) {
          case 'user_ack':
          case 'turn_start':
            break;
          case 'step_start':
            stopTraces(seg);
            if (seg.answerBuf.isNotEmpty) {
              seg.needParagraphBreak = true;
            }
            if (ev.id != null && ev.id!.isNotEmpty) {
              activeStepId = ev.id!;
            }
          case 'thinking_start':
            stopTraces(seg, thinkingOnly: true);
            if (seg.answerBuf.isNotEmpty) {
              seg.needParagraphBreak = true;
            }
            final thinkKey = '${aiId}_s${segments.length}_think_${ev.id ?? activeStepId}';
            final existingIdx = seg.traces.indexWhere((t) => t.id == thinkKey);
            if (existingIdx == -1) {
              seg.traces.add(
                TraceEntry(
                  id: thinkKey,
                  kind: TraceKind.thinking,
                  title: '思考',
                  excerpt: '开始推演…',
                  thinkContent: '',
                  isOpen: _openTraceKeys.contains('$aiId::$thinkKey'),
                  isStreaming: true,
                ),
              );
              rebuildAiMessage(typing: true, immediate: true);
            }
          case 'thinking':
            if (seg.answerBuf.isNotEmpty) {
              seg.needParagraphBreak = true;
            }
            final thinkKey = '${aiId}_s${segments.length}_think_${ev.id ?? activeStepId}';
            final buf = seg.stepThinkBufs.putIfAbsent(thinkKey, StringBuffer.new);
            final prevLen = buf.length;
            if (ev.replace) {
              buf.clear();
              seg.stepThinkExcerpts.remove(thinkKey);
            }
            final chunkText = ev.text ?? '';
            buf.write(chunkText);
            final cachedExcerpt = seg.stepThinkExcerpts[thinkKey];
            if (cachedExcerpt == null || cachedExcerpt.length < 48) {
              final sample = buf.length <= 220 ? buf.toString() : (cachedExcerpt ?? compactExcerpt(chunkText));
              seg.stepThinkExcerpts[thinkKey] = compactExcerpt(sample);
            }
            final idx = seg.traces.indexWhere((t) => t.id == thinkKey);
            for (var i = 0; i < seg.traces.length; i++) {
              if (i != idx &&
                  seg.traces[i].isStreaming &&
                  seg.traces[i].kind == TraceKind.thinking) {
                final old = seg.traces[i];
                seg.traces[i] = TraceEntry(
                  id: old.id,
                  kind: old.kind,
                  title: old.title,
                  excerpt: old.excerpt,
                  thinkContent: old.thinkContent,
                  toolInput: old.toolInput,
                  toolOutput: old.toolOutput,
                  completedTasks: old.completedTasks,
                  isOpen: _openTraceKeys.contains('$aiId::${old.id}'),
                  isStreaming: false,
                );
              }
            }
            final wasEmpty = prevLen == 0;
            final entry = TraceEntry(
              id: thinkKey,
              kind: TraceKind.thinking,
              title: '思考',
              excerpt: seg.stepThinkExcerpts[thinkKey] ?? '开始推演…',
              thinkContent: idx >= 0 ? seg.traces[idx].thinkContent : '',
              isOpen: _openTraceKeys.contains('$aiId::$thinkKey'),
              isStreaming: !ev.replace,
            );
            if (idx >= 0) {
              seg.traces[idx] = entry;
            } else {
              seg.traces.add(entry);
            }
            seg.dirtyThinkKeys.add(thinkKey);
            rebuildAiMessage(typing: true, immediate: ev.replace || wasEmpty);
          case 'tool_delta':
            stopTraces(seg, thinkingOnly: true);
            if (seg.answerBuf.isNotEmpty) {
              seg.needParagraphBreak = true;
            }
            final tid = ev.id ?? '${aiId}_tool_$activeStepId';
            final buf = seg.toolInputBufs.putIfAbsent(tid, StringBuffer.new);
            buf.write(ev.toolInput ?? '');
            final existingIdx = seg.traces.indexWhere((t) => t.id == tid);
            final old = existingIdx >= 0 ? seg.traces[existingIdx] : null;
            final title = (ev.toolName != null && ev.toolName!.isNotEmpty)
                ? ev.toolName!
                : (old?.title ?? '工具调用');
            if (isAskToolName(title)) {
              askToolIds.add(tid);
            }
            final inputStr = buf.toString();
            final entry = TraceEntry(
              id: tid,
              kind: TraceKind.tool,
              title: title,
              excerpt: inputStr.trim().isEmpty ? '准备调用…' : compactExcerpt(inputStr),
              toolInput: inputStr,
              toolOutput: old?.toolOutput,
              isOpen: _openTraceKeys.contains('$aiId::$tid'),
              isStreaming: true,
            );
            if (existingIdx >= 0) {
              seg.traces[existingIdx] = entry;
            } else {
              seg.traces.add(entry);
            }
            rebuildAiMessage(typing: true, immediate: existingIdx < 0);
          case 'tool_start':
            stopTraces(seg, thinkingOnly: true);
            if (seg.answerBuf.isNotEmpty) {
              seg.needParagraphBreak = true;
            }
            final tid = ev.id ?? '${aiId}_tool_${seg.traces.length}';
            final existingIdx = seg.traces.indexWhere((t) => t.id == tid);
            final old = existingIdx >= 0 ? seg.traces[existingIdx] : null;
            final title = (ev.toolName != null && ev.toolName!.isNotEmpty)
                ? ev.toolName!
                : (old?.title ?? '工具调用');
            if (isAskToolName(title)) {
              askToolIds.add(tid);
            }
            final inputStr = (ev.toolInput != null && ev.toolInput!.isNotEmpty)
                ? ev.toolInput!
                : (old?.toolInput ?? '{}');
            final entry = TraceEntry(
              id: tid,
              kind: TraceKind.tool,
              title: title,
              excerpt: compactExcerpt(inputStr),
              toolInput: inputStr,
              toolOutput: old?.toolOutput,
              isOpen: _openTraceKeys.contains('$aiId::$tid'),
              isStreaming: old?.toolOutput == null,
            );
            if (existingIdx >= 0) {
              seg.traces[existingIdx] = entry;
            } else {
              seg.traces.add(entry);
            }
            rebuildAiMessage(typing: true, immediate: true);
          case 'tool_done':
            final tid = ev.id ?? '${aiId}_tool_done';
            _LiveSegmentState? ownerSeg;
            var foundIdx = -1;
            for (var sIdx = segments.length - 1; sIdx >= 0; sIdx--) {
              final idx = segments[sIdx].traces.indexWhere((t) => t.id == tid);
              if (idx >= 0) {
                ownerSeg = segments[sIdx];
                foundIdx = idx;
                break;
              }
            }
            final targetSeg = ownerSeg ?? seg;
            var finishedAsk = askToolIds.contains(tid);
            final toolTitle = foundIdx >= 0
                ? targetSeg.traces[foundIdx].title
                : (ev.toolName ?? '工具结果');
            if (foundIdx >= 0) {
              final old = targetSeg.traces[foundIdx];
              if (isAskToolName(old.title)) finishedAsk = true;
              targetSeg.traces[foundIdx] = TraceEntry(
                id: old.id,
                kind: TraceKind.tool,
                title: old.title,
                excerpt: old.excerpt,
                thinkContent: old.thinkContent,
                toolInput: old.toolInput,
                toolOutput: ev.toolOutput ?? '已完成',
                completedTasks: old.completedTasks,
                isOpen: _openTraceKeys.contains('$aiId::$tid'),
                isStreaming: false,
              );
            } else {
              if (isAskToolName(ev.toolName)) finishedAsk = true;
              targetSeg.traces.add(TraceEntry(
                id: tid,
                kind: TraceKind.tool,
                title: toolTitle,
                excerpt: compactExcerpt(ev.toolOutput ?? ''),
                toolInput: '{}',
                toolOutput: ev.toolOutput ?? '',
                isStreaming: false,
              ));
            }
            if (toolTitle == 'draft_publish_plan' && ev.toolOutput != null) {
              try {
                final decoded = jsonDecode(ev.toolOutput!);
                if (decoded is Map &&
                    decoded['published'] == true &&
                    decoded['plan_card'] is Map) {
                  currentPlanCard = PlanCardAttachment.fromToolPayload(
                    (decoded['plan_card'] as Map).cast<String, dynamic>(),
                  );
                }
              } catch (_) {}
            } else if (toolTitle == 'pp_commit_setting_update' &&
                ev.toolOutput != null) {
              try {
                final decoded = jsonDecode(ev.toolOutput!);
                if (decoded is Map &&
                    decoded['committed'] == true &&
                    decoded['action'] == 'rename_novel') {
                  final res = decoded['result'];
                  final newTitle = res is Map
                      ? (res['title']?.toString().trim() ?? '')
                      : '';
                  if (newTitle.isNotEmpty) {
                    _applyRemoteNovelTitle(conv.novelId, newTitle);
                  }
                }
              } catch (_) {}
            } else if (toolTitle == 'pp_commit_blueprint_plan' &&
                ev.toolOutput != null) {
              try {
                final decoded = jsonDecode(ev.toolOutput!);
                if (decoded is Map && decoded['committed'] == true) {
                  final planHash = decoded['plan_hash']?.toString() ?? '';
                  final planId = decoded['plan_id']?.toString() ?? '';
                  PlanCardAttachment? target;
                  if (planId.isNotEmpty) target = findPlanCardById(planId);
                  if (target == null && planHash.isNotEmpty) {
                    for (var i = conv.messages.length - 1; i >= 0; i--) {
                      final pc = conv.messages[i].planCard;
                      if (pc != null && pc.planHash == planHash) {
                        target = pc;
                        break;
                      }
                    }
                  }
                  target ??= currentPlanCard;
                  if (target != null) {
                    target.committed = true;
                    target.committedAt = DateTime.now().toIso8601String();
                    target.preSnapshotId =
                        decoded['pre_snapshot_id']?.toString();
                    unawaited(_persistNovels());
                  }
                }
              } catch (_) {}
            }
            // Split 1a -> 1b once an `ask_user_question` sub-turn completes with output.
            if (finishedAsk &&
                identical(targetSeg, seg) &&
                (seg.answerBuf.isNotEmpty || seg.traces.isNotEmpty)) {
              stopTraces(seg);
              segments.add(_LiveSegmentState());
            }
            rebuildAiMessage(typing: true, immediate: true);
          case 'text':
            stopTraces(seg, thinkingOnly: true);
            final chunkText = ev.text ?? '';
            final firstText = seg.answerBuf.isEmpty;
            if (seg.needParagraphBreak && chunkText.isNotEmpty) {
              seg.needParagraphBreak = false;
              if (!seg.answerBuf.toString().endsWith('\n') &&
                  !chunkText.startsWith('\n')) {
                seg.answerBuf.write('\n\n');
              }
            }
            seg.answerBuf.write(chunkText);
            rebuildAiMessage(typing: true, immediate: firstText);
          case 'error':
            seg.fallbackBlocks = [
              AnswerBlock.paragraph(ev.text ?? '请求失败，请检查模型设置与 API 密钥。'),
            ];
            rebuildAiMessage(typing: false, immediate: true);
          case 'done':
            rebuildAiMessage(typing: false, immediate: true);
        }
      }
      final hasAnyText = segments.any(
        (s) => s.answerBuf.isNotEmpty || s.fallbackBlocks.isNotEmpty,
      );
      final hasAnyTrace = segments.any((s) => s.traces.isNotEmpty);
      if (token == _streamToken && !hasAnyText && currentPlanCard == null) {
        final syncErr = lg.lastSyncError;
        final reason = syncErr != null && syncErr.isNotEmpty
            ? '（配置同步异常：$syncErr）'
            : (!hasAnyTrace
                ? '（未收到模型流式输出，请检查 API Key、网络 DNS 及模型 ID 是否有效）'
                : '（本轮仅收到思考/工具轨迹，未返回最终正文）');
        segments.last.fallbackBlocks = [
          AnswerBlock.paragraph('模型未返回有效回复 $reason'),
        ];
        rebuildAiMessage(typing: false, immediate: true);
      }
    } catch (e) {
      if (token != _streamToken) return;
      segments.last.fallbackBlocks = [
        AnswerBlock.paragraph('调用本地 dsh 失败：$e'),
      ];
      rebuildAiMessage(typing: false, immediate: true);
    } finally {
      _streamFlushTimer?.cancel();
      _streamFlushTimer = null;
      if (token == _streamToken) {
        isSending = false;
        unawaited(_persistNovels());
        notifyListeners();
        unawaited(_refreshPlotPilotState());
      }
    }
  }

  void _applyRemoteNovelTitle(String novelId, String newTitle) {
    final clean = newTitle.trim();
    if (clean.isEmpty) return;
    final idx = novels.indexWhere((n) => n.id == novelId);
    if (idx == -1 || novels[idx].title == clean) return;
    novels[idx].title = clean;
    unawaited(_persistNovels());
    notifyListeners();
  }

  void toggleTraceOpen(ChatMessage msg, String traceId) {
    ChatMessage target = msg;
    for (final n in novels) {
      for (final c in n.conversations) {
        final idx = c.messages.indexWhere((m) => m.id == msg.id);
        if (idx != -1) {
          target = c.messages[idx];
          break;
        }
      }
    }
    final openKey = '${target.id}::$traceId';
    bool? currentOpen;
    for (final seg in target.effectiveSegments) {
      for (final t in seg.traces) {
        if (t.id == traceId) {
          currentOpen = t.isOpen;
          break;
        }
      }
      if (currentOpen != null) break;
    }
    if (currentOpen == null) {
      for (final t in target.traces) {
        if (t.id == traceId) {
          currentOpen = t.isOpen;
          break;
        }
      }
    }
    if (currentOpen == null) return;
    final nextOpen = !(_openTraceKeys.contains(openKey) ? true : currentOpen);
    if (nextOpen) {
      _openTraceKeys.add(openKey);
    } else {
      _openTraceKeys.remove(openKey);
    }
    for (final seg in target.effectiveSegments) {
      for (final t in seg.traces) {
        if (t.id == traceId) t.isOpen = nextOpen;
      }
    }
    for (final t in target.traces) {
      if (t.id == traceId) t.isOpen = nextOpen;
    }
    notifyListeners();
  }

  // ===================================================================
  // PlotPilot Autopilot, Chapters, Constraints & Snapshots
  // ===================================================================
  void toggleAutopilot() {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪，请等待 PRoot 启动后再试');
      return;
    }
    final ws = _ws;
    final targetNovel = activeNovel;
    if (ws.heartbeat.state == EngineRunState.running) {
      ws.heartbeat.state = EngineRunState.idle;
      ws.heartbeat.stageLabel = '已暂停';
      ws.heartbeat.latestLog = '已请求暂停 PlotPilot 自动推进。';
      unawaited(lg.plotpilot.stopAutopilot(targetNovel.id).catchError((e) {
        showToast('暂停引擎失败：$e');
      }));
      showToast('已暂停引擎推进');
    } else {
      _startAutopilotRun(targetChapterNumber: ws.heartbeat.activeChapterNumber);
    }
    notifyListeners();
  }

  void startAutopilotForChapter(int chapterNumber) {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪，请等待 PRoot 启动后再试');
      return;
    }
    if (_ws.heartbeat.state == EngineRunState.running) {
      showToast('PlotPilot 正在推进中（当前第 ${_ws.heartbeat.activeChapterNumber} 章），请等待完成或先暂停');
      return;
    }
    _startAutopilotRun(targetChapterNumber: chapterNumber);
    notifyListeners();
  }

  void _startAutopilotRun({required int targetChapterNumber}) {
    final lg = liveGateway!;
    final ws = _ws;
    final targetNovel = activeNovel;
    ws.heartbeat.state = EngineRunState.running;
    ws.heartbeat.stageLabel = '推进中';
    ws.heartbeat.activeChapterNumber = targetChapterNumber;
    ws.heartbeat.currentStepIndex = 1;
    ws.heartbeat.currentStepLabel = '1/10 · 准备章节上下文';
    ws.heartbeat.latestLog = '正在执行第 $targetChapterNumber 章推进…';
    ws.autopilotLogs.insert(
      0,
      '[${_nowTime()}] 启动自动推进 · 第 $targetChapterNumber 章',
    );
    unawaited(() async {
      try {
        await lg.ensureNovelExists(targetNovel);
        await lg.plotpilot.updateAutoApproveMode(
          targetNovel.id,
          !routing.preWriteReviewGate,
        );
        await lg.plotpilot.startAutopilot(targetNovel.id);
        _subscribeAutopilotSse();
      } catch (e) {
        if (_disposed) return;
        ws.heartbeat.state = EngineRunState.error;
        ws.heartbeat.stageLabel = '启动失败';
        ws.heartbeat.latestLog = 'PlotPilot 启动失败：$e';
        showToast('PlotPilot 启动失败：$e');
        notifyListeners();
      }
    }());
    showToast('已启动 PlotPilot 推进');
  }

  void resumeFromReview() {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪');
      return;
    }
    final ws = _ws;
    final prevState = ws.heartbeat.state;
    final prevStage = ws.heartbeat.stageLabel;
    final resolvedIds = <AgentInboxItem>[];
    ws.heartbeat.state = EngineRunState.running;
    ws.heartbeat.stageLabel = '推进中';
    ws.heartbeat.latestLog = '正在提交审阅结果并继续管线…';
    ws.autopilotLogs.insert(
      0,
      '[${_nowTime()}] 审阅放行/采纳 · 第 ${ws.heartbeat.activeChapterNumber} 章',
    );
    for (final item in ws.inboxItems) {
      if (item.severity == InboxSeverity.review && !item.resolved) {
        item.resolved = true;
        resolvedIds.add(item);
      }
    }
    final targetId = activeNovelId;
    unawaited(() async {
      try {
        final apStatus = await lg.plotpilot.getAutopilotStatus(targetId);
        final sid = (apStatus['active_invocation_session_id'] ??
                ws.heartbeat.reviewSessionId)
            .toString()
            .trim();
        final invStatus = (apStatus['active_invocation_status'] ??
                ws.heartbeat.reviewInvocationStatus)
            .toString()
            .trim();
        if (sid.isNotEmpty) {
          if (invStatus == 'awaiting_pre_call_review') {
            await lg.plotpilot.resumeAiInvocation(sid);
          } else if (invStatus == 'awaiting_acceptance' ||
              invStatus == 'awaiting_commit') {
            await lg.plotpilot.acceptAndCommitAiInvocation(sid);
          }
        }
        await lg.plotpilot.updateAutoApproveMode(
          targetId,
          !routing.preWriteReviewGate,
        );
        await lg.plotpilot.resumeAutopilot(targetId);
        ws.heartbeat.reviewSessionId = '';
        ws.heartbeat.reviewInvocationStatus = '';
        ws.heartbeat.reviewOperation = '';
        _subscribeAutopilotSse();
        await _refreshPlotPilotState();
      } catch (e) {
        if (_disposed) return;
        ws.heartbeat.state = prevState;
        ws.heartbeat.stageLabel = prevStage;
        for (final item in resolvedIds) {
          item.resolved = false;
        }
        showToast('PlotPilot 放行失败：$e');
        notifyListeners();
      }
    }());
    notifyListeners();
    showToast('已提交审阅并继续执行');
  }

  Future<Map<String, dynamic>> inspectActiveInvocation() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) return const {};
    var sid = _ws.heartbeat.reviewSessionId;
    if (sid.isEmpty) {
      final st = await lg.plotpilot.getAutopilotStatus(activeNovelId);
      sid = (st['active_invocation_session_id'] ?? '').toString().trim();
    }
    if (sid.isEmpty) return const {};
    return lg.plotpilot.getAiInvocation(sid);
  }

  Future<void> rejectActiveReview() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) return;
    final targetId = activeNovelId;
    try {
      final st = await lg.plotpilot.getAutopilotStatus(targetId);
      final sid = (st['active_invocation_session_id'] ??
              _ws.heartbeat.reviewSessionId)
          .toString()
          .trim();
      if (sid.isEmpty) {
        showToast('当前没有待驳回的 AI 会话');
        return;
      }
      await lg.plotpilot.rejectAiInvocation(sid);
      await lg.plotpilot.stopAutopilot(targetId).catchError((_) {});
      await _refreshPlotPilotState();
      showToast('已驳回本次 AI 产出');
    } catch (e) {
      showToast('驳回失败：$e');
    }
  }

  void togglePreWriteReviewGate(bool value) {
    routing.preWriteReviewGate = value;
    _persistSettings();
    notifyListeners();
    showToast(value ? '已开启章前 AI 审阅闸门' : '已关闭章前 AI 审阅闸门');
  }

  void resolveInboxApprove(String id) {
    final idx = inboxItems.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    inboxItems[idx].resolved = true;
    if (inboxItems[idx].severity == InboxSeverity.review &&
        heartbeat.state == EngineRunState.pausedForReview) {
      resumeFromReview();
      return;
    }
    notifyListeners();
    showToast('已确认处理');
  }

  void delegateInboxToChat(AgentInboxItem item) {
    addReference(
      RefAttachment(
        id: 'inbox_${item.id}',
        label: item.title,
        kind: 'proposal',
        payload: item.detail,
      ),
    );
    sendMessage(item.delegatePrompt);
  }

  void goChapter(int delta) {
    final ws = _ws;
    final next = ws.activeChapterIndex + delta;
    if (next < 0 || next >= ws.chapters.length) return;
    ws.activeChapterIndex = next;
    notifyListeners();
  }

  void selectChapterIndex(int index) {
    final ws = _ws;
    if (index < 0 || index >= ws.chapters.length) return;
    ws.activeChapterIndex = index;
    notifyListeners();
  }

  void updateChapterConstraint({
    required int chapterNumber,
    required String hint,
    required List<String> beats,
  }) {
    final idx = chapters.indexWhere((c) => c.number == chapterNumber);
    if (idx == -1) return;
    chapters[idx].generationHint = hint;
    chapters[idx].microBeats = beats;
    final lg = liveGateway;
    if (lg != null && runtimeStatus.plotpilotReady) {
      final targetId = activeNovelId;
      unawaited(() async {
        try {
          await lg.plotpilot.updateChapterHint(targetId, chapterNumber, hint);
          await lg.plotpilot.updateChapterMicroBeats(targetId, chapterNumber, beats);
        } catch (e) {
          showToast('同步章节约束失败：$e');
        }
      }());
    }
    notifyListeners();
    showToast('已更新第 $chapterNumber 章约束与微节拍');
  }

  void applyChapterContentEdit(int chapterNumber, String newBody) {
    final ws = _ws;
    final idx = ws.chapters.indexWhere((c) => c.number == chapterNumber);
    if (idx == -1) return;
    final trimmed = newBody.trim();
    ws.chapters[idx].bodyText = newBody;
    ws.chapters[idx].wordCount = trimmed.runes.length;
    final lg = liveGateway;
    if (lg != null && runtimeStatus.plotpilotReady) {
      final targetId = activeNovelId;
      unawaited(() async {
        try {
          await lg.plotpilot.updateChapterContent(targetId, chapterNumber, newBody);
          ws.autopilotLogs.insert(
            0,
            '[${_nowTime()}] PUT /chapters/$chapterNumber 已写回 PlotPilot',
          );
          notifyListeners();
        } catch (e) {
          showToast('写回失败：$e');
        }
      }());
    }
    notifyListeners();
    showToast('已保存章节内容');
  }

  Future<void> createManualSnapshot() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 引擎尚未就绪，暂无法创建快照');
      return;
    }
    final proj = activeNovel;
    try {
      await lg.ensureNovelExists(proj);
      await lg.plotpilot.createSnapshot(
        novelId: proj.id,
        name: '手动保护点 #${snapshots.length + 1}',
      );
      await _refreshPlotPilotState();
      showToast('已创建 PlotPilot 快照');
    } catch (e) {
      showToast('创建快照失败：$e');
    }
  }

  void rollbackToSnapshot(SnapshotRecord snap) {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪，无法执行回滚');
      return;
    }
    final targetId = activeNovelId;
    _ws.autopilotLogs.insert(
      0,
      '[${_nowTime()}] 请求回滚快照 ${snap.label}（第 ${snap.chapterNumber} 章）',
    );
    unawaited(() async {
      try {
        await lg.plotpilot.rollbackSnapshot(targetId, snap.id);
        await _refreshPlotPilotState();
        showToast('已回滚至「${snap.label}」');
      } catch (e) {
        showToast('回滚失败：$e');
      }
    }());
    notifyListeners();
  }

  void triggerReplayFromChapter(int chapterNumber) {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪');
      return;
    }
    _ws.autopilotLogs.insert(
      0,
      '[${_nowTime()}] 请求从第 $chapterNumber 章重演推进',
    );
    notifyListeners();
    showToast('已记录第 $chapterNumber 章重演请求');
  }

  // ===================================================================
  // Model Selection & Provider Settings Persistence
  // ===================================================================
  void selectChatModel(String modelName) {
    routing.chatModel = modelName;
    _persistSettings();
    notifyListeners();
    unawaited(_warmupActiveSession());
    showToast('已切换到 $modelName');
  }

  void updateThinkingIntensity(String v) {
    routing.thinkingIntensity = v;
    _persistSettings();
    notifyListeners();
    unawaited(_warmupActiveSession());
  }

  void updateContextWindow(String v) {
    routing.contextWindow = v;
    _persistSettings();
    notifyListeners();
  }

  void updateRoleRouting({
    String? writerModel,
    String? auxModel,
    String? embeddingModel,
    bool? crossChapterCache,
    bool? lcmEnabled,
  }) {
    if (writerModel != null) routing.writerModel = writerModel;
    if (auxModel != null) routing.auxModel = auxModel;
    if (embeddingModel != null) routing.embeddingModel = embeddingModel;
    if (crossChapterCache != null) {
      routing.plotPilotCrossChapterCache = crossChapterCache;
    }
    if (lcmEnabled != null) routing.lcmEnabled = lcmEnabled;
    _persistSettings();
    notifyListeners();
  }

  void toggleProviderExpanded(String id) {
    final p = providers.firstWhere((e) => e.id == id);
    p.expanded = !p.expanded;
    notifyListeners();
  }

  void updateProviderField(String id, {String? apiKey, String? baseUrl}) {
    final p = providers.firstWhere((e) => e.id == id);
    if (apiKey != null) p.apiKey = apiKey;
    if (baseUrl != null) p.baseUrl = baseUrl;
    _reconcileRoutingWithConnectedModels();
    _persistSettings();
    notifyListeners();
  }

  void updateProviderModel(
    String providerId,
    int index, {
    String? id,
    String? contextWindow,
    String? maxOutput,
  }) {
    final p = providers.firstWhere((e) => e.id == providerId);
    if (index < 0 || index >= p.models.length) return;
    if (id != null) p.models[index].id = id;
    if (contextWindow != null) p.models[index].contextWindow = contextWindow;
    if (maxOutput != null) p.models[index].maxOutput = maxOutput;
    _reconcileRoutingWithConnectedModels();
    _persistSettings();
    notifyListeners();
  }

  void addModelToProvider(String providerId, {String id = ''}) {
    final p = providers.firstWhere((e) => e.id == providerId);
    p.models.add(ProviderModelSpec(id: id, contextWindow: '128K', maxOutput: '8K'));
    _reconcileRoutingWithConnectedModels();
    _persistSettings();
    notifyListeners();
  }

  void removeModelFromProvider(String providerId, int index) {
    final p = providers.firstWhere((e) => e.id == providerId);
    if (index < 0 || index >= p.models.length) return;
    p.models.removeAt(index);
    _reconcileRoutingWithConnectedModels();
    _persistSettings();
    notifyListeners();
  }

  Future<void> fetchModelsForProvider(String providerId) async {
    final p = providers.firstWhere((e) => e.id == providerId);
    if (p.apiKey.trim().isEmpty) {
      showToast('请先填写 ${p.name} 的 API 密钥后再获取模型列表');
      return;
    }
    final lg = liveGateway;
    if (lg == null) {
      showToast('当前环境未连接本地 PRoot 运行时，可手动添加真实模型 ID');
      return;
    }
    if (!runtimeStatus.plotpilotReady) {
      showToast('PlotPilot 本地引擎尚未就绪，请稍候再试');
      return;
    }
    final existing =
        p.models.map((m) => m.id.trim()).where((e) => e.isNotEmpty).toSet();
    try {
      final fetched = await lg.fetchProviderModels(p);
      var added = 0;
      for (final rawId in fetched) {
        final id = rawId.trim();
        if (id.isNotEmpty && !existing.contains(id)) {
          p.models.add(
            ProviderModelSpec(id: id, contextWindow: '128K', maxOutput: '8K'),
          );
          existing.add(id);
          added++;
        }
      }
      _reconcileRoutingWithConnectedModels();
      await _persistSettings();
      notifyListeners();
      showToast(added > 0
          ? '已从 ${p.name} 拉取 $added 个真实模型'
          : '模型目录已是最新（共 ${fetched.length} 个）');
    } catch (e) {
      showToast('拉取失败：$e');
    }
  }

  void addCustomProvider(ProviderConfig config) {
    final idx = providers.indexWhere((p) => p.id == config.id);
    if (idx >= 0) {
      final cur = providers[idx];
      if (config.apiKey.trim().isNotEmpty) cur.apiKey = config.apiKey.trim();
      if (config.baseUrl.trim().isNotEmpty) cur.baseUrl = config.baseUrl.trim();
      for (final m in config.models) {
        if (m.id.trim().isNotEmpty &&
            !cur.models.any((e) => e.id.trim() == m.id.trim())) {
          cur.models.add(m);
        }
      }
      cur.expanded = true;
    } else {
      providers.add(config);
    }
    _reconcileRoutingWithConnectedModels();
    _persistSettings();
    notifyListeners();
    showToast('已保存提供商配置');
  }

  Future<void> _loadPersistedNovels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawNovels = prefs.getString('cangjie_novels_v1');
      if (rawNovels != null) {
        final decoded = jsonDecode(rawNovels);
        if (decoded is List && decoded.isNotEmpty) {
          final loaded = decoded
              .whereType<Map>()
              .map((m) => NovelProject.fromJson(m.cast<String, dynamic>()))
              .where((n) => n.id.isNotEmpty)
              .toList();
          if (loaded.isNotEmpty) {
            novels
              ..clear()
              ..addAll(loaded);
            for (final n in novels) {
              if (n.conversations.isEmpty) {
                n.conversations.add(
                  ConversationThread(
                    id: 'c_${n.id}',
                    novelId: n.id,
                    title: '新对话',
                  ),
                );
              }
              _workspaceFor(n.id);
            }
          }
        }
      }
      final savedNovelId = prefs.getString('cangjie_active_novel_v1');
      if (savedNovelId != null && novels.any((n) => n.id == savedNovelId)) {
        activeNovelId = savedNovelId;
      } else {
        activeNovelId = novels.first.id;
      }
      final savedConvId = prefs.getString('cangjie_active_conv_v1');
      final hasSavedConv = savedConvId != null &&
          novels.any((n) => n.conversations.any((c) => c.id == savedConvId));
      if (hasSavedConv) {
        activeConvId = savedConvId;
      } else {
        activeConvId = activeNovel.conversations.first.id;
      }
      final sessionSeeds = <String, String>{};
      for (final n in novels) {
        for (final c in n.conversations) {
          final sid = c.dshSessionId?.trim();
          if (sid != null && sid.isNotEmpty) {
            sessionSeeds[c.id] = sid;
          }
        }
      }
      if (sessionSeeds.isNotEmpty) {
        liveGateway?.seedConversationSessions(sessionSeeds);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persistNovels() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'cangjie_novels_v1',
        jsonEncode(novels.map((n) => n.toJson()).toList()),
      );
      await prefs.setString('cangjie_active_novel_v1', activeNovelId);
      await prefs.setString('cangjie_active_conv_v1', activeConvId);
    } catch (_) {}
  }

  Future<void> _loadPersistedSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawProv = prefs.getString('cangjie_providers_v1');
      if (rawProv != null) {
        final list = jsonDecode(rawProv);
        if (list is List && list.isNotEmpty) {
          final secretBridge = RuntimeBridge();
          var needsPlaintextMigration = false;
          final loadedProviders = <ProviderConfig>[];
          for (final m in list.whereType<Map>()) {
            final rawModels = m['models'] as List? ?? const [];
            final pid = m['id']?.toString() ?? 'custom';
            var parsedModels = rawModels
                .whereType<Map>()
                .map((mm) => ProviderModelSpec(
                      id: mm['id']?.toString() ?? '',
                      contextWindow:
                          mm['contextWindow']?.toString() ?? '128K',
                      maxOutput: mm['maxOutput']?.toString() ?? '8K',
                    ))
                .toList();
            final ids = parsedModels.map((x) => x.id).toSet();
            if (pid == 'deepseek' &&
                ids.length == 2 &&
                ids.contains('deepseek-chat') &&
                ids.contains('deepseek-reasoner')) {
              parsedModels = [
                ProviderModelSpec(
                    id: 'deepseek-flash',
                    contextWindow: '1048K',
                    maxOutput: '64K'),
                ProviderModelSpec(
                    id: 'deepseek-v4-pro',
                    contextWindow: '128K',
                    maxOutput: '64K'),
              ];
            }
            var resolvedKey = '';
            final encKey = m['apiKeyEnc']?.toString() ?? '';
            final plainKey = m['apiKey']?.toString() ?? '';
            if (encKey.isNotEmpty) {
              resolvedKey = (await secretBridge.decryptSecret(encKey)) ?? '';
            } else if (plainKey.isNotEmpty) {
              resolvedKey = plainKey;
              if (secretBridge.isSupportedPlatform) {
                needsPlaintextMigration = true;
              }
            }
            loadedProviders.add(ProviderConfig(
              id: pid,
              name: m['name']?.toString() ?? 'Custom',
              protocol: m['protocol']?.toString() ?? 'openai',
              apiKey: resolvedKey,
              baseUrl: m['baseUrl']?.toString() ?? '',
              models: parsedModels,
            ));
          }
          providers
            ..clear()
            ..addAll(loadedProviders);
          if (needsPlaintextMigration) {
            unawaited(_persistSettings());
          }
        }
      }
      final raw = prefs.getString('cangjie_routing_v1');
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        routing.chatModel = m['chatModel'] as String? ?? routing.chatModel;
        routing.writerModel =
            m['writerModel'] as String? ?? routing.writerModel;
        routing.auxModel = m['auxModel'] as String? ?? routing.auxModel;
        routing.embeddingModel =
            m['embeddingModel'] as String? ?? routing.embeddingModel;
        routing.thinkingIntensity =
            m['thinkingIntensity'] as String? ?? routing.thinkingIntensity;
        routing.contextWindow =
            m['contextWindow'] as String? ?? routing.contextWindow;
        routing.preWriteReviewGate =
            m['preWriteReviewGate'] as bool? ?? routing.preWriteReviewGate;
        routing.plotPilotCrossChapterCache =
            m['plotPilotCrossChapterCache'] as bool? ??
                routing.plotPilotCrossChapterCache;
        routing.lcmEnabled = m['lcmEnabled'] as bool? ?? routing.lcmEnabled;
      }
      _reconcileRoutingWithConnectedModels();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persistSettings() async {
    // Write local SharedPreferences immediately so UI/disk never lag behind network calls.
    try {
      final prefs = await SharedPreferences.getInstance();
      final secretBridge = RuntimeBridge();
      final serializedProviders = <Map<String, Object?>>[];
      for (final p in providers) {
        final rawKey = p.apiKey.trim();
        final encKey = rawKey.isNotEmpty ? await secretBridge.encryptSecret(rawKey) : null;
        serializedProviders.add({
          'id': p.id,
          'name': p.name,
          'protocol': p.protocol,
          if (encKey != null && encKey.isNotEmpty)
            'apiKeyEnc': encKey
          else
            'apiKey': p.apiKey,
          'baseUrl': p.baseUrl,
          'models': p.models
              .map((m) => {
                    'id': m.id,
                    'contextWindow': m.contextWindow,
                    'maxOutput': m.maxOutput,
                  })
              .toList(),
        });
      }
      await prefs.setString(
        'cangjie_providers_v1',
        jsonEncode(serializedProviders),
      );
      await prefs.setString(
        'cangjie_routing_v1',
        jsonEncode({
          'chatModel': routing.chatModel,
          'writerModel': routing.writerModel,
          'auxModel': routing.auxModel,
          'embeddingModel': routing.embeddingModel,
          'thinkingIntensity': routing.thinkingIntensity,
          'contextWindow': routing.contextWindow,
          'preWriteReviewGate': routing.preWriteReviewGate,
          'plotPilotCrossChapterCache': routing.plotPilotCrossChapterCache,
          'lcmEnabled': routing.lcmEnabled,
        }),
      );
    } catch (_) {}

    if (_disposed) return;
    final lg = liveGateway;
    if (lg != null) {
      lg.invalidateSettingsSync();
      _settingsSyncDebounce?.cancel();
      _settingsSyncDebounce = Timer(const Duration(milliseconds: 400), () {
        if (_disposed) return;
        if (runtimeStatus.plotpilotReady || runtimeStatus.dshReady) {
          unawaited(
            lg.syncSettings(
              providers: providers,
              routing: routing,
              activeNovelId: activeNovelId,
            ),
          );
        }
      });
    }
  }

  // ===================================================================
  // Android PRoot Runtime Supervision & Live State Sync
  // ===================================================================
  Future<void> _bootLiveRuntime() async {
    final lg = liveGateway;
    if (lg == null) return;
    // 零 token TCP+TLS 预热（仅真机 Android 执行，避免干扰桌面/测试环境）。
    if (_isAndroidHost()) {
      unawaited(() async {
        try {
          final sock = await SecureSocket.connect(
            'api.deepseek.com',
            443,
            timeout: const Duration(seconds: 3),
          );
          await sock.close();
        } catch (_) {}
      }());
    }
    _askSub ??= lg.incomingAsks.listen((askEv) {
      if (_disposed) return;
      final prevEventId = _activeAskEventId;
      if (prevEventId != null && prevEventId != askEv.eventId) {
        unawaited(lg.cancelAskEvent(prevEventId));
      }
      dismissKeyboardFocus();
      _activeAskEventId = askEv.eventId;
      activeAskConvId = activeConvId;
      askQuestions = askEv.questions;
      askIndex = 0;
      askCardVisible = true;
      askCardCollapsed = false;
      notifyListeners();
    });
    _askCancelSub ??= lg.incomingAskCancels.listen((canceledId) {
      if (_disposed) return;
      if (_activeAskEventId == canceledId) {
        _activeAskEventId = null;
        activeAskConvId = null;
        askCardVisible = false;
        askCardCollapsed = false;
        notifyListeners();
      }
    });
    try {
      runtimeStatus = await lg.ensureStarted();
      if (_disposed) return;
      notifyListeners();
    } catch (_) {}
    if (_disposed) return;
    _runtimePollTimer?.cancel();
    _runtimePollTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      unawaited(_pollRuntimeTick());
    });
    await _pollRuntimeTick();
  }

  int _readyPollCounter = 0;

  Future<void> _pollRuntimeTick() async {
    final lg = liveGateway;
    if (lg == null || _disposed || _isPolling) return;
    _isPolling = true;
    try {
      final wasReady = runtimeStatus.ready && _initialBackendSyncDone;
      if (wasReady) {
        _readyPollCounter++;
        // Once dual-core PRoot is warm & synced, throttle background polls (~6s)
        // and skip copying runtime logs on every tick until Logs dialog opens.
        if (_readyPollCounter % 5 != 0) return;
      }
      final prevStatus = runtimeStatus;
      final nextStatus = await lg.getRuntimeStatus();
      runtimeStatus = nextStatus;
      var changed = prevStatus.phase != nextStatus.phase ||
          prevStatus.ready != nextStatus.ready ||
          prevStatus.plotpilotReady != nextStatus.plotpilotReady ||
          prevStatus.dshReady != nextStatus.dshReady ||
          prevStatus.message != nextStatus.message ||
          prevStatus.progress != nextStatus.progress ||
          prevStatus.lastError != nextStatus.lastError;
      if (!runtimeStatus.ready) {
        final nextLogs = await lg.getRuntimeLogs();
        if (nextLogs.length != runtimeLogs.length) {
          runtimeLogs = nextLogs;
          changed = true;
        }
      }
      if (runtimeStatus.dshReady) {
        await lg.ensureDshConnected();
      }
      if ((runtimeStatus.plotpilotReady || runtimeStatus.dshReady) &&
          !_initialBackendSyncDone &&
          runtimeStatus.ready) {
        await lg.syncSettings(
          providers: providers,
          routing: routing,
          activeNovelId: activeNovelId,
        );
        final evicted = await lg.reconcileKnownSessions();
        if (evicted.isNotEmpty) {
          var evictedAny = false;
          for (final n in novels) {
            for (final c in n.conversations) {
              if (evicted.contains(c.id) && c.dshSessionId != null) {
                c.dshSessionId = null;
                evictedAny = true;
              }
            }
          }
          if (evictedAny) {
            unawaited(_persistNovels());
          }
        }
        await _syncNovelsFromPlotPilot();
        await _refreshPlotPilotState();
        _initialBackendSyncDone = true;
        changed = true;
        unawaited(_warmupActiveSession());
      }
      if (runtimeStatus.ready &&
          rightDrawerOpen &&
          heartbeat.state != EngineRunState.running &&
          (_readyPollCounter % 10 == 0)) {
        await _refreshPlotPilotState();
      }
      if (changed) notifyListeners();
    } catch (_) {
      // retry cleanly on next poll tick
    } finally {
      _isPolling = false;
    }
  }

  Future<void> _warmupActiveSession() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.dshReady) return;
    await lg.warmupSession(
      convId: activeConvId,
      novelId: activeNovelId,
      providers: providers,
      selectedModel: routing.chatModel,
      thinkingIntensity: routing.thinkingIntensity,
    );
  }

  Future<void> _syncNovelsFromPlotPilot() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady) return;
    try {
      final remote = await lg.plotpilot.listNovels();
      if (remote.isEmpty) return;
      final remoteIds = <String>{};
      var changed = false;
      for (final m in remote) {
        final rid = (m['id'] ?? m['novel_id'])?.toString().trim() ?? '';
        if (rid.isEmpty) continue;
        remoteIds.add(rid);
        if (rid.startsWith('__cangjie_')) continue;
        if (novels.any((n) => n.id == rid)) continue;
        final title = (m['title'] as String?)?.trim() ?? '未命名小说';
        final genre = (m['genre'] as String?)?.trim() ?? '网文连载';
        final proj = NovelProject(
          id: rid,
          title: title,
          subtitle: genre,
          genre: genre,
          gradientStart: const Color(0xFF3F4B5E),
          gradientEnd: const Color(0xFF1A2029),
          expanded: false,
          conversations: [
            ConversationThread(id: 'c_$rid', novelId: rid, title: '新对话'),
          ],
        );
        novels.add(proj);
        _workspaceFor(rid);
        changed = true;
      }
      // Prune stale automated probes and remotely deleted empty PlotPilot books
      final beforeLen = novels.length;
      novels.removeWhere((n) {
        if (remoteIds.contains(n.id)) return false;
        if (n.id.startsWith('__cangjie_')) return novels.length > 1;
        if (n.id.startsWith('p_') &&
            n.conversations.every((c) => c.messages.isEmpty)) {
          return true;
        }
        return false;
      });
      if (novels.isEmpty) {
        // Safety invariant: keep at least one active novel
        final first = remote.first;
        final rid = (first['id'] ?? first['novel_id'])?.toString().trim() ?? 'default';
        novels.add(NovelProject(
          id: rid,
          title: (first['title'] as String?)?.trim() ?? '未命名小说',
          subtitle: (first['genre'] as String?)?.trim() ?? '网文连载',
          genre: (first['genre'] as String?)?.trim() ?? '网文连载',
          gradientStart: const Color(0xFF3F4B5E),
          gradientEnd: const Color(0xFF1A2029),
          conversations: [
            ConversationThread(id: 'c_$rid', novelId: rid, title: '新对话'),
          ],
        ));
      }
      if (novels.length != beforeLen) {
        changed = true;
        if (!novels.any((n) => n.id == activeNovelId)) {
          activeNovelId = novels.first.id;
          activeConvId = novels.first.conversations.first.id;
        }
      }
      if (changed) {
        if (novels.length > 1 &&
            novels.any((n) => n.id == 'default') &&
            novels
                .firstWhere((n) => n.id == 'default')
                .conversations
                .every((c) => c.messages.isEmpty)) {
          novels.removeWhere((n) => n.id == 'default');
          _workspaces.remove('default');
          if (!novels.any((n) => n.id == activeNovelId)) {
            activeNovelId = novels.first.id;
            activeConvId = novels.first.conversations.first.id;
          }
        }
        await _persistNovels();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> refreshRuntimeLogs() async {
    final lg = liveGateway;
    if (lg == null) return;
    runtimeStatus = await lg.getRuntimeStatus();
    runtimeLogs = await lg.getRuntimeLogs();
    batteryOptimizationIgnored = await lg.isIgnoringBatteryOptimizations();
    notifyListeners();
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    final lg = liveGateway;
    if (lg == null) return;
    final ok = await lg.requestIgnoreBatteryOptimizations();
    if (!ok) {
      showToast('无法打开电池优化设置，请在系统设置中手动关闭限制');
      return;
    }
    batteryOptimizationIgnored = await lg.isIgnoringBatteryOptimizations();
    notifyListeners();
  }

  Future<void> stopLocalRuntime() async {
    final lg = liveGateway;
    if (lg == null) return;
    await lg.stopRuntime();
    runtimeStatus = await lg.getRuntimeStatus();
    showToast('已请求停止本地双核引擎');
    notifyListeners();
  }

  Future<void> restartLocalRuntime() async {
    final lg = liveGateway;
    if (lg == null) return;
    final modeLabel = runtimeStatus.launchMode == 'tawcroot' ? 'tawcroot' : 'PRoot';
    _initialBackendSyncDone = false;
    await lg.restartRuntime();
    showToast('正在重启本地 $modeLabel 双核引擎…');
    await refreshRuntimeLogs();
  }

  /// Called when the app returns to foreground (AppLifecycleState.resumed).
  /// Probes runtime health, non-destructively reconnects DSH WebSocket, and
  /// refreshes PlotPilot state without aborting any active turn or stream.
  Future<void> onAppResumed() async {
    final lg = liveGateway;
    if (lg == null || _disposed) return;
    try {
      final st = await lg.getRuntimeStatus();
      if (_disposed) return;
      runtimeStatus = st;
      batteryOptimizationIgnored = await lg.isIgnoringBatteryOptimizations();
      if (st.dshReady) {
        try {
          await lg.ensureDshConnected();
        } catch (_) {}
      }
      if (st.plotpilotReady && !_isPolling) {
        await _refreshPlotPilotState();
      }
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<void> _refreshPlotPilotState() async {
    final lg = liveGateway;
    if (lg == null || !runtimeStatus.plotpilotReady || _disposed) return;
    final targetNovelId = activeNovelId;
    final seq = ++_refreshSeq;
    try {
      final snap = await lg.fetchNovelSnapshot(targetNovelId);
      if (_disposed || seq != _refreshSeq) return;
      final ws = _workspaceFor(targetNovelId);
      if (snap.novelTitle != null && snap.novelTitle!.isNotEmpty) {
        final nIdx = novels.indexWhere((n) => n.id == targetNovelId);
        if (nIdx != -1 && novels[nIdx].title != snap.novelTitle) {
          novels[nIdx].title = snap.novelTitle!;
          unawaited(_persistNovels());
        }
      }
      ws.heartbeat.plotPilotCacheHitRate = snap.plotPilotCacheHitRate;
      ws.chapters
        ..clear()
        ..addAll(snap.chapters);
      ws.activeChapterIndex = ws.chapters.isEmpty
          ? 0
          : ws.activeChapterIndex.clamp(0, ws.chapters.length - 1);
      ws.characters
        ..clear()
        ..addAll(snap.characters);
      ws.worldDimensions
        ..clear()
        ..addAll(snap.worldDimensions);
      ws.storylines
        ..clear()
        ..addAll(snap.storylines);
      ws.foreshadows
        ..clear()
        ..addAll(snap.foreshadows);
      ws.knowledgeTriples
        ..clear()
        ..addAll(snap.triples);
      ws.logicBreakpoints
        ..clear()
        ..addAll(snap.breakpoints);
      ws.snapshots
        ..clear()
        ..addAll(snap.snapshots);
      ws.heartbeat.activeChapterNumber = snap.activeChapterNumber;
      ws.heartbeat.reviewSessionId = snap.reviewSessionId;
      ws.heartbeat.reviewInvocationStatus = snap.reviewInvocationStatus;
      ws.heartbeat.reviewOperation = snap.reviewOperation;
      if (snap.needsReview || snap.autopilotStatus == 'paused_for_review') {
        ws.heartbeat.state = EngineRunState.pausedForReview;
        if (snap.reviewInvocationStatus == 'awaiting_acceptance') {
          ws.heartbeat.stageLabel = '产出待采纳';
          ws.heartbeat.latestLog = '本章内容已生成完毕，请点「采纳并入库」写入正史并完成审计。';
        } else if (snap.reviewInvocationStatus == 'awaiting_commit') {
          ws.heartbeat.stageLabel = '待提交正史';
        } else {
          ws.heartbeat.stageLabel = '等待放行确认';
        }
      } else if (snap.autopilotStatus == 'running') {
        ws.heartbeat.state = EngineRunState.running;
        ws.heartbeat.stageLabel = '推进中';
        if (targetNovelId == activeNovelId) _subscribeAutopilotSse();
      } else {
        ws.heartbeat.state = EngineRunState.idle;
        ws.heartbeat.stageLabel = '空闲';
      }
      if (targetNovelId == activeNovelId) notifyListeners();
    } catch (_) {
      // Novel may not exist on PlotPilot until synced
    }
  }

  void _subscribeAutopilotSse() {
    final lg = liveGateway;
    if (lg == null || _disposed) return;
    final targetNovelId = activeNovelId;
    if (_sseNovelId == targetNovelId && _autopilotSseSub != null) return;
    _autopilotSseSub?.cancel();
    _sseNovelId = targetNovelId;
    StreamSubscription<Map<String, dynamic>>? sub;
    sub = lg.plotpilot.subscribeAutopilotStream(targetNovelId).listen(
      (ev) {
        if (_disposed) return;
        final ws = _workspaceFor(targetNovelId);
        if (ev['type'] == 'stream_error') {
          if (identical(_autopilotSseSub, sub)) {
            _autopilotSseSub = null;
            _sseNovelId = null;
          }
          if (targetNovelId == activeNovelId) unawaited(_refreshPlotPilotState());
          return;
        }
        final msg = ev['message']?.toString() ?? ev['chunk']?.toString();
        if (msg != null && msg.isNotEmpty) {
          ws.heartbeat.latestLog = msg;
          ws.autopilotLogs.insert(0, '[${_nowTime()}] $msg');
          if (ws.autopilotLogs.length > 150) ws.autopilotLogs.removeLast();
        }
        if (ev['step_index'] is num) {
          ws.heartbeat.currentStepIndex = (ev['step_index'] as num).toInt();
        }
        if (ev['step_name'] is String) {
          ws.heartbeat.currentStepLabel =
              '${ws.heartbeat.currentStepIndex}/${ws.heartbeat.totalSteps} · ${ev['step_name']}';
        }
        if (ev['type'] == 'paused_for_review' ||
            ev['status'] == 'paused_for_review') {
          ws.heartbeat.state = EngineRunState.pausedForReview;
          ws.heartbeat.stageLabel = '等待审阅确认';
          if (targetNovelId == activeNovelId) unawaited(_refreshPlotPilotState());
        } else if (ev['type'] == 'completed' || ev['status'] == 'idle') {
          ws.heartbeat.state = EngineRunState.idle;
          ws.heartbeat.stageLabel = '空闲 · 已更新';
          if (targetNovelId == activeNovelId) unawaited(_refreshPlotPilotState());
        }
        if (targetNovelId == activeNovelId) notifyListeners();
      },
      onError: (_) {
        if (identical(_autopilotSseSub, sub)) {
          _autopilotSseSub = null;
          _sseNovelId = null;
        }
      },
      onDone: () {
        if (identical(_autopilotSseSub, sub)) {
          _autopilotSseSub = null;
          _sseNovelId = null;
        }
      },
    );
    _autopilotSseSub = sub;
  }

  String _nowTime() {
    final d = DateTime.now();
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';
  }

  void _seedInitialData() {
    providers.addAll([
      ProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: 'deepseek',
        apiKey: '',
        baseUrl: 'https://api.deepseek.com/v1',
        models: [
          ProviderModelSpec(
              id: 'deepseek-flash', contextWindow: '1048K', maxOutput: '64K'),
          ProviderModelSpec(
              id: 'deepseek-v4-pro', contextWindow: '128K', maxOutput: '64K'),
        ],
      ),
      ProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        protocol: 'openai',
        apiKey: '',
        baseUrl: 'https://api.openai.com/v1',
      ),
      ProviderConfig(
        id: 'anthropic',
        name: 'Anthropic',
        protocol: 'anthropic',
        apiKey: '',
        baseUrl: 'https://api.anthropic.com',
      ),
    ]);

    novels.add(
      NovelProject(
        id: 'default',
        title: '未命名小说',
        subtitle: '待创建设定',
        genre: '网文连载',
        gradientStart: const Color(0xFF3F4B5E),
        gradientEnd: const Color(0xFF1A2029),
        expanded: true,
        conversations: [
          ConversationThread(id: 'c_default', novelId: 'default', title: '新对话'),
        ],
      ),
    );
    _workspaces['default'] = _NovelWorkspaceState();
    activeNovelId = 'default';
    activeConvId = 'c_default';
  }

  /// 使用用户当前已连接的模型执行一次轻量非流式任务（思考翻译 / 阅读页划词改写 / 设定变动判断）。
  Future<String?> runLightweightAiTask({
    required String system,
    required String user,
    int maxTokens = 2048,
    double temperature = 0.25,
  }) async {
    ProviderConfig? provider;
    String modelId = '';
    final candidates = [routing.auxModel, routing.chatModel, routing.writerModel];
    for (final spec in candidates) {
      final trimmed = spec.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('/')) {
        final slash = trimmed.indexOf('/');
        final pid = trimmed.substring(0, slash);
        final mid = trimmed.substring(slash + 1);
        final match = connectedProviders.where((p) => p.id == pid).firstOrNull;
        if (match != null && mid.isNotEmpty) {
          provider = match;
          modelId = mid;
          break;
        }
      }
      for (final p in connectedProviders) {
        if (p.models.any((m) => m.id == trimmed)) {
          provider = p;
          modelId = trimmed;
          break;
        }
      }
      if (provider != null) break;
    }
    if (provider == null && connectedProviders.isNotEmpty) {
      provider = connectedProviders.first;
      modelId = provider.models.isNotEmpty ? provider.models.first.id : '';
    }
    if (provider == null || modelId.isEmpty) {
      showToast('请先在设置里配置可用的模型 API');
      return null;
    }
    final apiKey = provider.apiKey.trim();
    final isAnthropic = provider.protocol.toLowerCase() == 'anthropic';
    final rawBase = provider.baseUrl.trim().isNotEmpty
        ? provider.baseUrl.trim()
        : (isAnthropic ? 'https://api.anthropic.com' : 'https://api.deepseek.com');
    final base = rawBase.endsWith('/') ? rawBase.substring(0, rawBase.length - 1) : rawBase;
    final uri = isAnthropic
        ? Uri.parse(base.endsWith('/v1') ? '$base/messages' : '$base/v1/messages')
        : Uri.parse(base.endsWith('/v1') ? '$base/chat/completions' : '$base/v1/chat/completions');

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      if (isAnthropic) {
        req.headers.set('x-api-key', apiKey);
        req.headers.set('anthropic-version', '2023-06-01');
        req.write(jsonEncode({
          'model': modelId,
          'max_tokens': maxTokens,
          'temperature': temperature,
          'system': system,
          'messages': [
            {'role': 'user', 'content': user},
          ],
        }));
      } else {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
        req.write(jsonEncode({
          'model': modelId,
          'max_tokens': maxTokens,
          'temperature': temperature,
          'messages': [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': user},
          ],
        }));
      }
      final resp = await req.close().timeout(const Duration(seconds: 40));
      final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 40));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        showToast('请求失败（HTTP ${resp.statusCode}），请检查模型配置');
        return null;
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      if (isAnthropic) {
        final content = decoded['content'];
        if (content is List) {
          return content
              .whereType<Map>()
              .map((e) => (e['text'] ?? '').toString())
              .where((s) => s.isNotEmpty)
              .join('\n')
              .trim();
        }
      } else {
        final choices = decoded['choices'];
        if (choices is List && choices.isNotEmpty && choices.first is Map) {
          final msg = (choices.first as Map)['message'];
          if (msg is Map && msg['content'] != null) {
            return msg['content'].toString().trim();
          }
        }
      }
      return null;
    } catch (_) {
      showToast('请求超时或网络异常，请稍后重试');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 按需将 AI 思考过程翻译为自然中文（缓存由 UI 层持有，不阻塞流式输出）。
  Future<String?> translateThinkingText(String rawThinking) {
    final clipped = rawThinking.length > 6000
        ? rawThinking.substring(0, 6000)
        : rawThinking;
    return runLightweightAiTask(
      system: '你是专业翻译助手。请将用户的 AI 思考过程准确翻译成自然流畅的简体中文，保留书名、角色名、代码标识与工具名原文，只输出译文。',
      user: clipped,
      maxTokens: 2048,
      temperature: 0.1,
    );
  }

  /// 阅读页划词改写：传入选中片段、前后上下文、指令及角色口吻锚点，仅返回替换后的片段正文。
  Future<String?> rewriteReaderPassage({
    required String selectedText,
    required String beforeContext,
    required String afterContext,
    required String instruction,
  }) {
    final voiceHint = characters
        .take(6)
        .map((c) => '${c.name}（${c.roleSummary}；${c.voiceStyle}）')
        .where((s) => s.trim().isNotEmpty)
        .join('、');
    final buffer = StringBuffer()
      ..writeln('【前文语境】\n${beforeContext.isEmpty ? '（段首）' : beforeContext}\n')
      ..writeln('【待改写片段】\n$selectedText\n')
      ..writeln('【后文语境】\n${afterContext.isEmpty ? '（段尾）' : afterContext}\n');
    if (voiceHint.isNotEmpty) {
      buffer.writeln('【主要角色与口吻约束】\n$voiceHint\n');
    }
    buffer.writeln('【作者修改要求】\n$instruction');
    return runLightweightAiTask(
      system: '你是资深中文商业网文编辑。只改写【待改写片段】，保持与前后文无缝衔接、符合角色口吻与网文节奏，不擅自改写未提及的核心事实与时间线；只输出改写后的纯文本片段，不要加引号、标题或解释。',
      user: buffer.toString(),
      maxTokens: 1600,
      temperature: 0.65,
    );
  }

  /// 检测手动或划词改稿是否涉及剧情事实/设定变动（先做确定性关键词/实体变动检测）。
  bool detectSettingChangeRisk(String originalText, String revisedText) {
    if (originalText.trim() == revisedText.trim()) return false;
    final normOld = originalText.trim();
    final normNew = revisedText.trim();
    // 1. 检查关键数字/时间锚点变化（如“三年前”->“七年前”）
    final numRe = RegExp(r'([一二三四五六七八九十百千万两\d]+(?:年|月|日|天|岁|章|重|阶|层|枚|块|两|贯))');
    final oldNums = numRe.allMatches(normOld).map((m) => m.group(0)!).toSet();
    final newNums = numRe.allMatches(normNew).map((m) => m.group(0)!).toSet();
    if (oldNums.length != newNums.length || !oldNums.containsAll(newNums)) {
      return true;
    }
    // 2. 检查已知角色名是否增删（可能涉及出场/归属变更）
    for (final ch in characters) {
      final name = ch.name.trim();
      if (name.length < 2) continue;
      if (normOld.contains(name) != normNew.contains(name)) {
        return true;
      }
    }
    // 3. 检查强事实词变更（死亡/背叛/身份/毁坏/获得等）
    const factMarkers = ['死', '杀', '亡', '毁', '碎', '丢', '失', '得', '赠', '叛', '师', '父', '母', '秘', '印', '契'];
    for (final m in factMarkers) {
      if (normOld.contains(m) != normNew.contains(m)) {
        return true;
      }
    }
    return false;
  }

  /// 将作者满意的改写片段存为 Few-Shot 文风样本（同步写入 PlotPilot Voice Vault）。
  Future<bool> saveStyleSample({
    required int chapterNumber,
    required String aiOriginal,
    required String authorRefined,
    String sceneType = 'general',
  }) async {
    final lg = liveGateway;
    if (lg == null) {
      showToast('仅真机连接后端后可保存文风样本');
      return false;
    }
    try {
      final id = await lg.plotpilot.addVoiceSample(
        novelId: activeNovelId,
        chapterNumber: chapterNumber,
        aiOriginal: aiOriginal,
        authorRefined: authorRefined,
        sceneType: sceneType,
      );
      showToast(id != null ? '已存为文风样本，后续章节会自动参考' : '文风样本已提交');
      return true;
    } catch (_) {
      showToast('保存文风样本失败，请确认引擎运行中');
      return false;
    }
  }

  /// 触发下游演化快照真实重建（Level 3）。
  Future<void> triggerEvolutionReplayFrom(int chapterNumber) async {
    final lg = liveGateway;
    if (lg == null) return;
    try {
      final res = await lg.plotpilot.replayEvolutionFrom(activeNovelId, chapterNumber);
      final rebuilt = (res['rebuilt_chapters'] as List?)?.length ?? 0;
      showToast(rebuilt > 0 ? '已重建 $rebuilt 章下游演化快照' : '已标记下游快照待重算');
      unawaited(_refreshPlotPilotState());
    } catch (_) {
      showToast('下游重算失败，请稍后重试');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _toastTimer?.cancel();
    _streamFlushTimer?.cancel();
    _runtimePollTimer?.cancel();
    _settingsSyncDebounce?.cancel();
    _askSub?.cancel();
    _askCancelSub?.cancel();
    _autopilotSseSub?.cancel();
    liveGateway?.dispose();
    super.dispose();
  }
}
