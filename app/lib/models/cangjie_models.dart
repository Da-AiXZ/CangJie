import 'package:material_ui/material_ui.dart';

/// Kind of trace row rendered above an AI response.
enum TraceKind { thinking, tool, completed }

/// Structured trace block inside an AI message.
class TraceEntry {
  final String id;
  final TraceKind kind;
  final String title;
  final String excerpt;
  final String? thinkContent;
  final String? toolInput;
  final String? toolOutput;
  final List<String> completedTasks;
  bool isOpen;
  bool isStreaming;

  TraceEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.excerpt = '',
    this.thinkContent,
    this.toolInput,
    this.toolOutput,
    this.completedTasks = const [],
    this.isOpen = false,
    this.isStreaming = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'excerpt': excerpt,
        if (thinkContent != null) 'thinkContent': thinkContent,
        if (toolInput != null) 'toolInput': toolInput,
        if (toolOutput != null) 'toolOutput': toolOutput,
        'completedTasks': completedTasks,
      };

  factory TraceEntry.fromJson(Map<String, dynamic> j) {
    final k = TraceKind.values.firstWhere(
      (e) => e.name == j['kind'],
      orElse: () => TraceKind.thinking,
    );
    return TraceEntry(
      id: (j['id'] as String?) ?? '',
      kind: k,
      title: (j['title'] as String?) ?? '',
      excerpt: (j['excerpt'] as String?) ?? '',
      thinkContent: j['thinkContent'] as String?,
      toolInput: j['toolInput'] as String?,
      toolOutput: j['toolOutput'] as String?,
      completedTasks: (j['completedTasks'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }
}

enum AnswerBlockType {
  heading,
  paragraph,
  bulletList,
  steps,
  prose,
  table,
  code,
  quote,
  divider,
  tail,
}

/// Rich content block inside an AI response body.
class AnswerBlock {
  final AnswerBlockType type;
  final String text;
  final int headingLevel;
  final String? codeLanguage;
  final List<String> items;
  final List<int> stepNumbers;
  final String? tableTitle;
  final List<String> tableHeaders;
  final List<List<String>> tableRows;

  const AnswerBlock({
    required this.type,
    this.text = '',
    this.headingLevel = 2,
    this.codeLanguage,
    this.items = const [],
    this.stepNumbers = const [],
    this.tableTitle,
    this.tableHeaders = const [],
    this.tableRows = const [],
  });

  factory AnswerBlock.heading(String text, {int level = 2}) =>
      AnswerBlock(type: AnswerBlockType.heading, text: text, headingLevel: level);

  factory AnswerBlock.paragraph(String text) =>
      AnswerBlock(type: AnswerBlockType.paragraph, text: text);

  factory AnswerBlock.tail(String text) =>
      AnswerBlock(type: AnswerBlockType.tail, text: text);

  factory AnswerBlock.bullets(List<String> items) =>
      AnswerBlock(type: AnswerBlockType.bulletList, items: items);

  factory AnswerBlock.steps(List<String> items, {List<int> stepNumbers = const []}) =>
      AnswerBlock(type: AnswerBlockType.steps, items: items, stepNumbers: stepNumbers);

  factory AnswerBlock.prose(List<String> paragraphs) =>
      AnswerBlock(type: AnswerBlockType.prose, items: paragraphs);

  factory AnswerBlock.code(String code, {String? language}) =>
      AnswerBlock(type: AnswerBlockType.code, text: code, codeLanguage: language);

  factory AnswerBlock.quote(String text) =>
      AnswerBlock(type: AnswerBlockType.quote, text: text);

  factory AnswerBlock.divider() =>
      const AnswerBlock(type: AnswerBlockType.divider);

  factory AnswerBlock.table({
    required String title,
    required List<String> headers,
    required List<List<String>> rows,
  }) =>
      AnswerBlock(
        type: AnswerBlockType.table,
        tableTitle: title,
        tableHeaders: headers,
        tableRows: rows,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'text': text,
        'headingLevel': headingLevel,
        if (codeLanguage != null) 'codeLanguage': codeLanguage,
        'items': items,
        if (stepNumbers.isNotEmpty) 'stepNumbers': stepNumbers,
        if (tableTitle != null) 'tableTitle': tableTitle,
        'tableHeaders': tableHeaders,
        'tableRows': tableRows,
      };

  factory AnswerBlock.fromJson(Map<String, dynamic> j) {
    final t = AnswerBlockType.values.firstWhere(
      (e) => e.name == j['type'],
      orElse: () => AnswerBlockType.paragraph,
    );
    return AnswerBlock(
      type: t,
      text: (j['text'] as String?) ?? '',
      headingLevel: (j['headingLevel'] as num?)?.toInt() ?? 2,
      codeLanguage: j['codeLanguage'] as String?,
      items: (j['items'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      stepNumbers: (j['stepNumbers'] as List?)
              ?.whereType<num>()
              .map((e) => e.toInt())
              .toList() ??
          const [],
      tableTitle: j['tableTitle'] as String?,
      tableHeaders:
          (j['tableHeaders'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
      tableRows: (j['tableRows'] as List?)
              ?.whereType<List>()
              .map((r) => r.map((c) => c.toString()).toList())
              .toList() ??
          const [],
    );
  }
}

enum MessageRole { user, assistant }

/// Chronological sub-turn segment within one assistant message (e.g. 1a before Ask -> 1b after Ask).
class ChatSegment {
  final List<TraceEntry> traces;
  final List<AnswerBlock> blocks;

  const ChatSegment({
    this.traces = const [],
    this.blocks = const [],
  });

  Map<String, dynamic> toJson() => {
        'traces': traces.map((t) => t.toJson()).toList(),
        'blocks': blocks.map((b) => b.toJson()).toList(),
      };

  factory ChatSegment.fromJson(Map<String, dynamic> j) => ChatSegment(
        traces: (j['traces'] as List?)
                ?.whereType<Map>()
                .map((e) => TraceEntry.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const [],
        blocks: (j['blocks'] as List?)
                ?.whereType<Map>()
                .map((e) => AnswerBlock.fromJson(e.cast<String, dynamic>()))
                .toList() ??
            const [],
      );
}

/// Structured pre-write blueprint Plan Card emitted by `draft_publish_plan`.
class PlanCardAttachment {
  final String planId;
  final String planHash;
  final String novelId;
  final String title;
  final String summary;
  final String markdownPreview;
  final int ironRuleCount;
  final int characterCount;
  final int worldSettingCount;
  final int foreshadowCount;
  final int openingChapterCount;
  final List<String> pendingItems;
  final Map<String, dynamic> draftJson;
  bool committed;
  String? committedAt;
  String? preSnapshotId;

  PlanCardAttachment({
    required this.planId,
    required this.planHash,
    required this.novelId,
    required this.title,
    required this.summary,
    this.markdownPreview = '',
    this.ironRuleCount = 0,
    this.characterCount = 0,
    this.worldSettingCount = 0,
    this.foreshadowCount = 0,
    this.openingChapterCount = 0,
    this.pendingItems = const [],
    this.draftJson = const {},
    this.committed = false,
    this.committedAt,
    this.preSnapshotId,
  });

  Map<String, dynamic> toJson() => {
        'planId': planId,
        'planHash': planHash,
        'novelId': novelId,
        'title': title,
        'summary': summary,
        'markdownPreview': markdownPreview,
        'ironRuleCount': ironRuleCount,
        'characterCount': characterCount,
        'worldSettingCount': worldSettingCount,
        'foreshadowCount': foreshadowCount,
        'openingChapterCount': openingChapterCount,
        'pendingItems': pendingItems,
        'draftJson': draftJson,
        'committed': committed,
        if (committedAt != null) 'committedAt': committedAt,
        if (preSnapshotId != null) 'preSnapshotId': preSnapshotId,
      };

  factory PlanCardAttachment.fromJson(Map<String, dynamic> j) => PlanCardAttachment(
        planId: (j['planId'] as String?) ?? '',
        planHash: (j['planHash'] as String?) ?? '',
        novelId: (j['novelId'] as String?) ?? '',
        title: (j['title'] as String?) ?? '立项蓝图终稿',
        summary: (j['summary'] as String?) ?? '',
        markdownPreview: (j['markdownPreview'] as String?) ?? '',
        ironRuleCount: (j['ironRuleCount'] as num?)?.toInt() ?? 0,
        characterCount: (j['characterCount'] as num?)?.toInt() ?? 0,
        worldSettingCount: (j['worldSettingCount'] as num?)?.toInt() ?? 0,
        foreshadowCount: (j['foreshadowCount'] as num?)?.toInt() ?? 0,
        openingChapterCount: (j['openingChapterCount'] as num?)?.toInt() ?? 0,
        pendingItems: (j['pendingItems'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        draftJson: (j['draftJson'] as Map?)?.cast<String, dynamic>() ?? const {},
        committed: (j['committed'] as bool?) ?? false,
        committedAt: j['committedAt'] as String?,
        preSnapshotId: j['preSnapshotId'] as String?,
      );

  factory PlanCardAttachment.fromToolPayload(Map<String, dynamic> p) {
    final counts = (p['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    return PlanCardAttachment(
      planId: (p['plan_id'] as String?) ?? '',
      planHash: (p['plan_hash'] as String?) ?? '',
      novelId: (p['novel_id'] as String?) ?? '',
      title: (p['title'] as String?) ?? '立项蓝图终稿',
      summary: (p['summary'] as String?) ?? '',
      markdownPreview: (p['markdown_preview'] as String?) ?? '',
      ironRuleCount: (counts['iron_rules'] as num?)?.toInt() ?? 0,
      characterCount: (counts['characters'] as num?)?.toInt() ?? 0,
      worldSettingCount: (counts['world_settings'] as num?)?.toInt() ?? 0,
      foreshadowCount: (counts['foreshadows'] as num?)?.toInt() ?? 0,
      openingChapterCount: (counts['opening_chapters'] as num?)?.toInt() ?? 0,
      pendingItems: (p['pending_items'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      draftJson: (p['draft'] as Map?)?.cast<String, dynamic>() ?? const {},
      committed: false,
    );
  }
}

/// One chat turn in a conversation thread.
class ChatMessage {
  final String id;
  final String? requestId;
  final MessageRole role;
  final String plainText;
  final List<RefAttachment> attachments;
  final List<TraceEntry> traces;
  final List<AnswerBlock> blocks;
  final List<ChatSegment> segments;
  PlanCardAttachment? planCard;
  bool isTyping;
  int streamedChars;

  ChatMessage({
    required this.id,
    this.requestId,
    required this.role,
    this.plainText = '',
    this.attachments = const [],
    this.traces = const [],
    this.blocks = const [],
    this.segments = const [],
    this.planCard,
    this.isTyping = false,
    this.streamedChars = 999999,
  });

  List<ChatSegment> get effectiveSegments {
    if (segments.isNotEmpty) return segments;
    if (traces.isEmpty && blocks.isEmpty) return const [];
    return [ChatSegment(traces: traces, blocks: blocks)];
  }

  static int countAnswerChars(List<AnswerBlock> targetBlocks) {
    var count = 0;
    for (final b in targetBlocks) {
      count += b.text.length;
      for (final item in b.items) {
        count += item.length;
      }
      for (final row in b.tableRows) {
        for (final cell in row) {
          count += cell.length;
        }
      }
    }
    return count;
  }

  int get totalAnswerChars {
    var count = 0;
    for (final seg in effectiveSegments) {
      count += countAnswerChars(seg.blocks);
    }
    return count;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (requestId != null) 'requestId': requestId,
        'role': role.name,
        'plainText': plainText,
        'attachments': attachments.map((a) => a.toJson()).toList(),
        'traces': traces.map((t) => t.toJson()).toList(),
        'blocks': blocks.map((b) => b.toJson()).toList(),
        if (segments.isNotEmpty)
          'segments': segments.map((s) => s.toJson()).toList(),
        if (planCard != null) 'planCard': planCard!.toJson(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final r = MessageRole.values.firstWhere(
      (e) => e.name == j['role'],
      orElse: () => MessageRole.user,
    );
    return ChatMessage(
      id: (j['id'] as String?) ?? '',
      requestId: j['requestId'] as String?,
      role: r,
      plainText: (j['plainText'] as String?) ?? '',
      attachments: (j['attachments'] as List?)
              ?.whereType<Map>()
              .map((e) => RefAttachment.fromJson(e.cast<String, dynamic>()))
              .toList() ??
          const [],
      traces: (j['traces'] as List?)
              ?.whereType<Map>()
              .map((e) => TraceEntry.fromJson(e.cast<String, dynamic>()))
              .toList() ??
          const [],
      blocks: (j['blocks'] as List?)
              ?.whereType<Map>()
              .map((e) => AnswerBlock.fromJson(e.cast<String, dynamic>()))
              .toList() ??
          const [],
      segments: (j['segments'] as List?)
              ?.whereType<Map>()
              .map((e) => ChatSegment.fromJson(e.cast<String, dynamic>()))
              .toList() ??
          const [],
      planCard: j['planCard'] is Map
          ? PlanCardAttachment.fromJson(
              (j['planCard'] as Map).cast<String, dynamic>(),
            )
          : null,
      isTyping: false,
      streamedChars: 999999,
    );
  }
}

/// Reference chip or file attachment attached to the composer.
class RefAttachment {
  final String id;
  final String label;
  final String kind; // 'chapter' | 'character' | 'foreshadow' | 'passage' | 'file' | 'image'
  final String? payload;

  const RefAttachment({
    required this.id,
    required this.label,
    required this.kind,
    this.payload,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'kind': kind,
        if (payload != null) 'payload': payload,
      };

  factory RefAttachment.fromJson(Map<String, dynamic> j) => RefAttachment(
        id: (j['id'] as String?) ?? '',
        label: (j['label'] as String?) ?? '',
        kind: (j['kind'] as String?) ?? 'passage',
        payload: j['payload'] as String?,
      );
}

/// One conversation inside a novel project.
class ConversationThread {
  final String id;
  final String novelId;
  String title;
  String? dshSessionId;
  final List<ChatMessage> messages;

  ConversationThread({
    required this.id,
    required this.novelId,
    required this.title,
    this.dshSessionId,
    List<ChatMessage>? messages,
  }) : messages = messages ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'novelId': novelId,
        'title': title,
        if (dshSessionId != null) 'dshSessionId': dshSessionId,
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  factory ConversationThread.fromJson(Map<String, dynamic> j) =>
      ConversationThread(
        id: (j['id'] as String?) ?? '',
        novelId: (j['novelId'] as String?) ?? '',
        title: (j['title'] as String?) ?? '新对话',
        dshSessionId: (j['dshSessionId'] as String?)?.trim().isNotEmpty == true
            ? (j['dshSessionId'] as String).trim()
            : null,
        messages: (j['messages'] as List?)
                ?.whereType<Map>()
                .map((m) => ChatMessage.fromJson(m.cast<String, dynamic>()))
                .toList() ??
            [],
      );
}

/// Novel project shown in left drawer and bound to PlotPilot.
class NovelProject {
  final String id;
  final String title;
  final String subtitle;
  final String genre;
  final Color gradientStart;
  final Color gradientEnd;
  bool expanded;
  final List<ConversationThread> conversations;

  NovelProject({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.genre,
    required this.gradientStart,
    required this.gradientEnd,
    this.expanded = true,
    List<ConversationThread>? conversations,
  }) : conversations = conversations ?? [];

  String get markChar {
    var cleaned = title.trim();
    cleaned = cleaned.replaceAll(RegExp(r'^[（(【\[]待定[）)】\]]\s*'), '');
    cleaned = cleaned.replaceAll(RegExp(r'^[\s\[【（(《「『“"·—\-]+'), '');
    cleaned = cleaned.replaceAll(RegExp(r'^(暂代|暂定)[《「『“"\s]*'), '');
    final it = cleaned.runes.iterator;
    if (it.moveNext()) return String.fromCharCode(it.current);
    final orig = title.trim().runes.iterator;
    return orig.moveNext() ? String.fromCharCode(orig.current) : '书';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'genre': genre,
        'gradientStart': gradientStart.toARGB32(),
        'gradientEnd': gradientEnd.toARGB32(),
        'expanded': expanded,
        'conversations': conversations.map((c) => c.toJson()).toList(),
      };

  factory NovelProject.fromJson(Map<String, dynamic> j) => NovelProject(
        id: (j['id'] as String?) ?? '',
        title: (j['title'] as String?) ?? '未命名小说',
        subtitle: (j['subtitle'] as String?) ?? '设定筹备中',
        genre: (j['genre'] as String?) ?? '网文连载',
        gradientStart: Color((j['gradientStart'] as int?) ?? 0xFF3F4B5E),
        gradientEnd: Color((j['gradientEnd'] as int?) ?? 0xFF1A2029),
        expanded: (j['expanded'] as bool?) ?? true,
        conversations: (j['conversations'] as List?)
                ?.whereType<Map>()
                .map((c) =>
                    ConversationThread.fromJson(c.cast<String, dynamic>()))
                .toList() ??
            [],
      );
}

/// Interactive A/B/C/D ask card item.
class AskQuestionItem {
  final String id;
  final String prompt;
  final List<MapEntry<String, String>> options;
  final Map<String, String> exactLabels;
  String? selectedKey; // 'A', 'B', 'C', 'OTHER'
  String otherText;

  AskQuestionItem({
    required this.id,
    required this.prompt,
    required this.options,
    this.exactLabels = const {},
    this.selectedKey,
    this.otherText = '',
  });
}

/// Selectable model option in bottom sheet (strictly backed by connected providers).
class ModelOption {
  final String name;
  final String ratio;
  final String iconKey;
  final String providerId;
  final String providerName;
  final bool isSubItem;

  const ModelOption({
    required this.name,
    required this.ratio,
    required this.iconKey,
    this.providerId = '',
    this.providerName = '',
    this.isSubItem = false,
  });
}

/// Provider model spec inside Settings sheet.
class ProviderModelSpec {
  String id;
  String contextWindow;
  String maxOutput;
  bool expanded;

  ProviderModelSpec({
    required this.id,
    this.contextWindow = '128K',
    this.maxOutput = '8K',
    this.expanded = false,
  });
}

/// API Provider configuration synced to both dsh & PlotPilot.
class ProviderConfig {
  final String id;
  final String name;
  final String protocol; // 'openai' | 'anthropic' | 'deepseek' | 'google'
  String apiKey;
  String baseUrl;
  bool expanded;
  final List<ProviderModelSpec> models;

  ProviderConfig({
    required this.id,
    required this.name,
    required this.protocol,
    this.apiKey = '',
    this.baseUrl = '',
    this.expanded = false,
    List<ProviderModelSpec>? models,
  }) : models = models ?? [];

  bool get isConnected => apiKey.trim().isNotEmpty;
}

/// Unified role-based model routing synced between dsh and PlotPilot.
class RoleModelRouting {
  String chatModel;
  String writerModel;
  String auxModel;
  String embeddingModel;
  String thinkingIntensity; // '低' | '高' | '极致'
  String contextWindow; // '300K' | '600K' | '1M'
  bool preWriteReviewGate;
  bool plotPilotCrossChapterCache;
  bool lcmEnabled;

  RoleModelRouting({
    this.chatModel = '',
    this.writerModel = '',
    this.auxModel = '',
    this.embeddingModel = '未启用（使用本地回退）',
    this.thinkingIntensity = '极致',
    this.contextWindow = '1M',
    this.preWriteReviewGate = false,
    this.plotPilotCrossChapterCache = false,
    this.lcmEnabled = true,
  });
}

// =====================================================================
// PlotPilot Engine & Agent-Centric Right Drawer Models
// =====================================================================

enum EngineRunState { idle, running, pausedForReview, error }

class PipelineStepStatus {
  final int index;
  final String name;
  final String status; // 'done' | 'active' | 'pending' | 'warn'
  final String detail;

  const PipelineStepStatus({
    required this.index,
    required this.name,
    required this.status,
    this.detail = '',
  });
}

class PlotPilotHeartbeat {
  EngineRunState state;
  String stageLabel;
  int activeChapterNumber;
  int currentStepIndex;
  int totalSteps;
  String currentStepLabel;
  String latestLog;
  double dshCacheHitRate;
  double plotPilotCacheHitRate;
  String reviewSessionId;
  String reviewInvocationStatus;
  String reviewOperation;
  List<PipelineStepStatus> steps;

  PlotPilotHeartbeat({
    required this.state,
    required this.stageLabel,
    required this.activeChapterNumber,
    required this.currentStepIndex,
    this.totalSteps = 10,
    required this.currentStepLabel,
    required this.latestLog,
    this.dshCacheHitRate = 0.0,
    this.plotPilotCacheHitRate = 0.0,
    this.reviewSessionId = '',
    this.reviewInvocationStatus = '',
    this.reviewOperation = '',
    List<PipelineStepStatus>? steps,
  }) : steps = steps ?? [];
}

enum InboxSeverity { review, conflict, proposal }

class AgentInboxItem {
  final String id;
  final InboxSeverity severity;
  final String title;
  final String detail;
  final String primaryLabel;
  final String delegatePrompt;
  bool resolved;

  AgentInboxItem({
    required this.id,
    required this.severity,
    required this.title,
    required this.detail,
    required this.primaryLabel,
    required this.delegatePrompt,
    this.resolved = false,
  });
}

class ChapterItem {
  final int number;
  final String volumeLabel;
  final String title;
  final String statusLabel; // '初稿' | '二稿' | '草稿' | '未生成'
  int wordCount;
  final double tensionScore; // 0..10
  final String goal;
  final String conflict;
  final String hook;
  String generationHint;
  List<String> microBeats;
  String bodyText;
  final String auditSummary;

  ChapterItem({
    required this.number,
    required this.volumeLabel,
    required this.title,
    required this.statusLabel,
    required this.wordCount,
    required this.tensionScore,
    required this.goal,
    required this.conflict,
    required this.hook,
    this.generationHint = '',
    this.microBeats = const [],
    this.bodyText = '',
    this.auditSummary = '审定 · 待阅',
  });
}

class CharacterProfile {
  final String id;
  final String name;
  final String roleSummary;
  final List<String> tags;
  final Color c1;
  final Color c2;
  final bool isCurrentPov;
  final String voiceStyle;
  final String psycheState;
  final String povBoundary;

  const CharacterProfile({
    required this.id,
    required this.name,
    required this.roleSummary,
    required this.tags,
    required this.c1,
    required this.c2,
    this.isCurrentPov = false,
    required this.voiceStyle,
    required this.psycheState,
    required this.povBoundary,
  });
}

class WorldDimensionItem {
  final String dimension;
  final String fieldName;
  final String value;

  const WorldDimensionItem({
    required this.dimension,
    required this.fieldName,
    required this.value,
  });
}

class StorylineBranch {
  final String id;
  final String title;
  final String typeLabel;
  final String chapterRange;
  final String summary;
  final Color accentColor;

  const StorylineBranch({
    required this.id,
    required this.title,
    required this.typeLabel,
    required this.chapterRange,
    required this.summary,
    required this.accentColor,
  });
}

class ForeshadowItem {
  final String id;
  final String glyph;
  final String title;
  final String subtitle;
  final String status; // '未回收' | '已埋' | '已回收'
  final String detail;

  const ForeshadowItem({
    required this.id,
    required this.glyph,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.detail,
  });
}

class KnowledgeTriple {
  final String id;
  final String subject;
  final String relation;
  final String object;
  final int chapterNumber;
  final bool confirmed;

  const KnowledgeTriple({
    required this.id,
    required this.subject,
    required this.relation,
    required this.object,
    required this.chapterNumber,
    required this.confirmed,
  });
}

class LogicBreakpointItem {
  final String id;
  final String severity;
  final String title;
  final String description;
  final int chapterNumber;

  const LogicBreakpointItem({
    required this.id,
    required this.severity,
    required this.title,
    required this.description,
    required this.chapterNumber,
  });
}

class SnapshotRecord {
  final String id;
  final int chapterNumber;
  final String label;
  final String timestamp;
  final String trigger;

  const SnapshotRecord({
    required this.id,
    required this.chapterNumber,
    required this.label,
    required this.timestamp,
    required this.trigger,
  });
}

class DecisionLedgerSummary {
  final List<String> confirmedAnchors;
  final List<String> activeIterations;
  final List<MapEntry<String, String>> rejectedOptions;

  const DecisionLedgerSummary({
    required this.confirmedAnchors,
    required this.activeIterations,
    required this.rejectedOptions,
  });
}
