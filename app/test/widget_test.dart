import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cangjie_app/main.dart';
import 'package:cangjie_app/models/cangjie_models.dart';
import 'package:cangjie_app/screens/home_shell.dart';
import 'package:cangjie_app/services/cangjie_controller.dart';
import 'package:cangjie_app/services/live_cangjie_gateway.dart';
import 'package:cangjie_app/services/runtime_bridge.dart';
import 'package:cangjie_app/widgets/cangjie_icons.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Cangjie drawers reopen cleanly, start free of fake demo data, and render empty standalone pages safely',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const CangjieApp());
    await tester.pumpAndSettle();

    // Clean start: zero fake demo titles or fake models
    expect(find.text('重写《长夜将明》第一卷'), findsNothing);
    expect(find.text('未配置模型'), findsOneWidget);
    expect(find.text('DeepSeek-V4.1-Flash'), findsNothing);

    // Model sheet shows empty guide with zero fake models
    await tester.tap(find.text('未配置模型'));
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('暂无可用模型'), findsOneWidget);
    expect(find.text('去配置 API 密钥'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_close_btn')));
    await tester.pumpAndSettle();

    // 1st open Left Drawer -> close -> 2nd open Left Drawer
    await tester.tap(find.byWidgetPredicate(
      (w) => w is CangjieIcon && w.name == 'menu_left',
    ));
    await tester.pumpAndSettle();
    expect(find.text('创建小说'), findsOneWidget);
    expect(find.text('长夜将明'), findsNothing);
    expect(find.text('雾港短篇集'), findsNothing);

    await tester.tapAt(const Offset(360, 300));
    await tester.pumpAndSettle();
    expect(find.text('创建小说'), findsNothing);

    await tester.tap(find.byWidgetPredicate(
      (w) => w is CangjieIcon && w.name == 'menu_left',
    ));
    await tester.pumpAndSettle();
    expect(find.text('创建小说'), findsOneWidget);

    // Create a fresh novel via modal and verify clean workspace
    await tester.tap(find.text('创建小说'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '太初洪荒录');
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    // Open Right Drawer twice & verify zero fake data (no 沈砚, no 99%, no AUTOPILOT_PAUSE)
    await tester.tap(find.byWidgetPredicate(
      (w) => w is CangjieIcon && w.name == 'dots_h',
    ));
    await tester.pumpAndSettle();
    expect(find.text('PlotPilot 引擎台'), findsOneWidget);
    expect(find.text('当前小说暂无章节正文'), findsOneWidget);
    expect(find.text('雨夜的第七封信'), findsNothing);

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byWidgetPredicate(
      (w) => w is CangjieIcon && w.name == 'dots_h',
    ));
    await tester.pumpAndSettle();
    expect(find.text('PlotPilot 引擎台'), findsOneWidget);

    // Open Bible & Cast standalone page in empty state
    await tester.ensureVisible(find.text('设定与人物'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设定与人物'));
    await tester.pumpAndSettle();
    expect(find.text('角色阵容与声线边界'), findsOneWidget);
    expect(find.text('沈砚'), findsNothing);
    expect(find.textContaining('暂无角色卡'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pumpAndSettle();

    // Open Pipeline & Snapshots standalone page in empty state
    await tester.tap(find.text('流水线与快照'));
    await tester.pumpAndSettle();
    expect(find.text('BaseStoryPipeline 十步管线'), findsOneWidget);
    expect(find.text('当前小说尚未启动十步推进管线'), findsOneWidget);
    expect(find.text('当前小说暂无保护快照'), findsOneWidget);
  });

  test('Only configured providers surface real models with authentic monochrome logos', () {
    final c = CangjieController();
    addTearDown(c.dispose);
    expect(c.availableModelOptions, isEmpty);
    expect(c.routing.chatModel, isEmpty);

    c.updateProviderField('deepseek', apiKey: 'sk-real-ds');
    expect(
      c.availableModelOptions.map((m) => m.name),
      containsAll(['deepseek-flash', 'deepseek-v4-pro']),
    );
    expect(c.availableModelOptions.every((m) => m.iconKey == 'deepseek'), isTrue);
    expect(c.routing.chatModel, 'deepseek-flash');

    c.addCustomProvider(ProviderConfig(
      id: 'openrouter',
      name: 'OpenRouter',
      protocol: 'openai',
      apiKey: 'sk-or-123',
      baseUrl: 'https://openrouter.ai/api/v1',
      models: [ProviderModelSpec(id: 'anthropic/claude-3.7-sonnet')],
    ));
    final claudeOpt = c.availableModelOptions
        .firstWhere((m) => m.name == 'anthropic/claude-3.7-sonnet');
    expect(claudeOpt.iconKey, 'claude');

    c.updateProviderField('deepseek', apiKey: '');
    expect(c.availableModelOptions.any((m) => m.name == 'deepseek-flash'), isFalse);
    expect(c.routing.chatModel, 'anthropic/claude-3.7-sonnet');
  });

  test('Novels isolate workspaces strictly and activeChapter stays null when empty', () async {
    final c = CangjieController();
    addTearDown(c.dispose);
    expect(c.activeChapter, isNull);
    expect(c.characters, isEmpty);
    expect(c.heartbeat.dshCacheHitRate, 0.0);

    c.createNovel('卷一洪荒');
    final firstId = c.activeNovelId;
    c.chapters.add(ChapterItem(
      number: 1,
      volumeLabel: '第 01 章',
      title: '开天试笔',
      statusLabel: '草稿',
      wordCount: 120,
      tensionScore: 7.0,
      goal: '测试目标',
      conflict: '测试冲突',
      hook: '测试钩子',
    ));
    expect(c.chapters.length, 1);

    // Creating a second novel creates an isolated empty workspace
    c.createNovel('卷二星海');
    expect(c.activeNovelId, isNot(firstId));
    expect(c.activeNovel.title, '卷二星海');
    expect(c.chapters, isEmpty);
    expect(c.activeChapter, isNull);

    // Switching back to the first novel's conversation restores its isolated state
    final firstConv = c.novels.firstWhere((n) => n.id == firstId).conversations.first;
    c.selectConversation(firstConv.id);
    expect(c.activeNovelId, firstId);
    expect(c.chapters.length, 1);
    expect(c.chapters.first.title, '开天试笔');
  });

  testWidgets(
      'Model sheet omits duplicate effort bar, Config picker does not wake keyboard, AskCard folds cleanly, old conv opens at bottom, and cancel stops typing state',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final c = CangjieController(enableLiveRuntime: false);
    addTearDown(c.dispose);
    c.updateProviderField('deepseek', apiKey: 'sk-test-real');

    // Populate a multi-message conversation so opening it tests scroll-to-bottom
    final conv = c.activeConversation;
    for (var i = 0; i < 12; i++) {
      conv.messages.add(ChatMessage(
        id: 'u_$i',
        role: MessageRole.user,
        plainText: '第$i轮用户输入设定问题',
      ));
      conv.messages.add(ChatMessage(
        id: 'a_$i',
        role: MessageRole.assistant,
        blocks: [
          AnswerBlock.heading('第$i轮分析'),
          AnswerBlock.paragraph('这是**加粗内容**与`代码片段`。\n\n第$i轮结尾。'),
        ],
      ));
    }

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pumpAndSettle();

    // Latest message sits visible on open while earliest message scrolled off-top
    expect(find.text('第11轮分析'), findsOneWidget);

    // Focus composer first, then open Model Sheet & Config picker -> closing must NOT re-wake focus
    final composerFocus =
        tester.widget<TextField>(find.byType(TextField).first).focusNode!;
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    expect(composerFocus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.text('deepseek-flash').first);
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('思考程度'), findsNothing);
    expect(composerFocus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('模型配置与路由'), findsOneWidget);
    expect(find.text('思考强度'), findsOneWidget);

    await tester.tap(find.text('思考强度'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('低').last);
    await tester.pumpAndSettle();
    expect(composerFocus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.tap(find.byKey(const Key('sheet_close_btn')));
    await tester.pumpAndSettle();
    expect(composerFocus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    // Collapsible AskCard -> collapse to bar -> expand back -> skip all
    c.openAskCard([
      AskQuestionItem(
        id: 'q1',
        prompt: '洪荒采用哪种架构？',
        options: const [MapEntry('A', '天地人三道')],
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('折叠'), findsOneWidget);
    await tester.tap(find.text('折叠'));
    await tester.pumpAndSettle();
    expect(find.text('展开作答'), findsOneWidget);
    await tester.tap(find.text('展开作答'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部跳过'));
    await tester.pumpAndSettle();
    expect(c.askCardVisible, isFalse);

    // Cancel clears typing & streaming trace immediately
    c.activeConversation.messages.add(ChatMessage(
      id: 'm_cancel',
      role: MessageRole.assistant,
      traces: [
        TraceEntry(
          id: 't1',
          kind: TraceKind.thinking,
          title: '思考',
          excerpt: '推演中',
          thinkContent: '正在推演洪荒时间线节点',
          isStreaming: true,
        ),
      ],
      isTyping: true,
    ));
    c.isSending = true;
    c.contentRevision++;
    c.notifyListeners();
    await tester.pump(const Duration(milliseconds: 120));
    // No duplicate '正在推演 ' placeholder while a streaming thinking trace is already visible.
    expect(find.text('正在推演 '), findsNothing);
    expect(find.text('正在推演洪荒时间线节点'), findsWidgets);

    await c.cancelActiveTurn();
    await tester.pumpAndSettle();
    expect(c.isSending, isFalse);
    expect(c.activeConversation.messages.last.isTyping, isFalse);
    expect(c.activeConversation.messages.last.traces.last.isStreaming, isFalse);
    expect(find.text('正在推演 '), findsNothing);
  });

  testWidgets(
      'Topbar fades 0%->100% transparent, Markdown table renders full 2-col width + snake_case, and sheet never overlaps prior page',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final c = CangjieController(enableLiveRuntime: false);
    addTearDown(c.dispose);
    c.updateProviderField('deepseek', apiKey: 'sk-test-real');

    const md = '''
已调用 pp_list_novels 和 ledger_bind_novel。

| 职责 | 说明 |
| --- | --- |
| **流派对齐** | 动手前先加载对应流派常识卡（洪荒、凡人修仙等） |
''';
    c.activeConversation.messages.add(ChatMessage(
      id: 'u1',
      role: MessageRole.user,
      plainText: '简单介绍一下你自己',
    ));
    c.activeConversation.messages.add(ChatMessage(
      id: 'a1',
      role: MessageRole.assistant,
      blocks: [
        AnswerBlock.paragraph('已调用 pp_list_novels 和 ledger_bind_novel。'),
        AnswerBlock.table(
          title: 'Markdown 表格',
          headers: const ['职责', '说明'],
          rows: const [
            ['**流派对齐**', '动手前先加载对应流派常识卡（洪荒、凡人修仙等）'],
          ],
        ),
      ],
    ));

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pumpAndSettle();

    // 1. Verify topbar gradient goes from opaque (alpha 1.0) at top to transparent (alpha 0.0) at bottom
    final gradContainer =
        tester.widget<Container>(find.byKey(const Key('chat_topbar_gradient')));
    final deco = gradContainer.decoration! as BoxDecoration;
    final grad = deco.gradient! as LinearGradient;
    expect(grad.begin, Alignment.topCenter);
    expect(grad.end, Alignment.bottomCenter);
    expect(grad.colors.first.a, closeTo(1.0, 0.01));
    expect(grad.colors.last.a, closeTo(0.0, 0.01));

    // 2. Verify Markdown table header & first column + snake_case identifiers are intact
    expect(md, contains('pp_list_novels'));
    expect(find.textContaining('pp_list_novels', findRichText: true), findsOneWidget);
    expect(find.textContaining('职责', findRichText: true), findsOneWidget);
    expect(find.textContaining('流派对齐', findRichText: true), findsOneWidget);
    final tableBox = tester.getSize(find.byType(Table));
    expect(tableBox.width, closeTo(361, 20));
    expect(
      find.descendant(
        of: find.byType(Table),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );

    // 3. Open settings sheet -> close -> open models sheet: must NEVER overlap settings over models
    c.openSheet('settings');
    await tester.pumpAndSettle();
    expect(find.text('模型配置与路由'), findsNothing);
    expect(find.textContaining('填入各提供商的 API 密钥'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_close_btn')));
    await tester.pumpAndSettle();

    // Reopen as 'models' and sample opening animation frames
    await tester.tap(find.text('deepseek-flash').first);
    for (final ms in const [16, 40, 80, 140, 240]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(find.text('选择模型'), findsOneWidget);
      expect(find.textContaining('填入各提供商的 API 密钥'), findsNothing);
    }
    await tester.pumpAndSettle();

    // Also navigate models -> config -> close -> reopen models: must NOT overlap config
    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('模型配置与路由'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sheet_close_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('deepseek-flash').first);
    for (final ms in const [16, 40, 80, 140, 240]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(find.text('选择模型'), findsOneWidget);
      expect(find.text('模型配置与路由'), findsNothing);
    }
    await tester.pumpAndSettle();
  });

  testWidgets('Headings stay left-aligned while streaming and multi-segment 1a/1b renders in chronological order',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final c = CangjieController();
    addTearDown(c.dispose);
    c.activeConversation.messages.addAll([
      ChatMessage(id: 'u_seg', role: MessageRole.user, plainText: '环境检查'),
      ChatMessage(
        id: 'a_seg',
        role: MessageRole.assistant,
        isTyping: true,
        streamedChars: 999999,
        segments: [
          ChatSegment(
            traces: [
              TraceEntry(
                id: 't_1a',
                kind: TraceKind.thinking,
                title: '思考',
                excerpt: '1a 思考摘要',
              ),
              TraceEntry(
                id: 't_ask',
                kind: TraceKind.tool,
                title: 'ask_user_question',
                excerpt: '{}',
                toolOutput: 'ok',
              ),
            ],
            blocks: [
              AnswerBlock.heading('1. 项目基础', level: 3),
              AnswerBlock.table(
                title: 'Markdown 表格',
                headers: const ['项', '状态'],
                rows: const [
                  ['书名', '洪荒'],
                ],
              ),
            ],
          ),
          ChatSegment(
            traces: [
              TraceEntry(
                id: 't_1b',
                kind: TraceKind.tool,
                title: 'ledger_record',
                excerpt: '{}',
                toolOutput: 'saved',
              ),
            ],
            blocks: [
              AnswerBlock.heading('1b 后续方案', level: 3),
            ],
          ),
        ],
      ),
    ]);

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pump(const Duration(milliseconds: 120));

    // Headings remain strictly left-aligned even mid-animation while streaming
    final h1a = tester.getTopLeft(find.textContaining('1. 项目基础', findRichText: true));
    expect(h1a.dx, lessThan(40));

    // Chronological order: 1a summary is strictly above 1b tool row, which is above 1b summary
    final askTrace = tester.getTopLeft(find.text('ask_user_question'));
    final trace1b = tester.getTopLeft(find.text('ledger_record'));
    final h1b = tester.getTopLeft(find.textContaining('1b 后续方案', findRichText: true));
    expect(askTrace.dy, lessThan(h1a.dy));
    expect(h1a.dy, lessThan(trace1b.dy));
    expect(trace1b.dy, lessThan(h1b.dy));

    await c.cancelActiveTurn();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    final h1aDone = tester.getTopLeft(find.textContaining('1. 项目基础', findRichText: true));
    expect(h1aDone.dx, lessThan(40));
  });

  testWidgets(
      'Inline Plan Card renders below AI summary without blocking chat and opens PlanBlueprintPage on tap',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final c = CangjieController(enableLiveRuntime: false);
    addTearDown(c.dispose);
    await tester.pump();
    // Default DeepSeek seed exposes v4flash/v4pro models & auxModel defaults to inherit ('')
    final ds = c.providers.firstWhere((p) => p.id == 'deepseek');
    expect(ds.models.map((m) => m.id).toList(), ['deepseek-flash', 'deepseek-v4-pro']);
    expect(c.routing.auxModel, isEmpty);

    c.activeConversation.messages.add(
      ChatMessage(
        id: 'ai_plan_msg',
        role: MessageRole.assistant,
        blocks: [AnswerBlock.paragraph('已完成四阶段立项总策划并经红队审计 PASS，请检阅终稿：')],
        planCard: PlanCardAttachment(
          planId: 'plan_abcd1234',
          planHash: 'abcd1234abcd1234',
          novelId: c.activeNovelId,
          title: '《我的武器都是规则系》立项蓝图终稿',
          summary: '脑洞 / 规则系 · 1 条核心铁律 · 2 名角色 · 前 3 章微节拍就绪',
          ironRuleCount: 1,
          characterCount: 2,
          openingChapterCount: 3,
          draftJson: {
            'novel_id': c.activeNovelId,
            'novel_meta': {
              'title': '我的武器都是规则系',
              'genre': '脑洞 / 规则系',
              'premise': '每把武器附带无视境界差的绝对规则',
            },
            'iron_rules': [
              {'topic_key': 'weapon_rule', 'summary': '无视修为境界差，严禁添加边界限制'},
            ],
            'characters': [
              {'name': '陆沉', 'role': '主角', 'description': '铁匠少年'},
            ],
            'opening_chapters': [
              {
                'chapter_number': 1,
                'title': '欠债三文',
                'generation_hint': '首秀绝对规则反杀',
                'micro_beats': [
                  {'description': '债主堵门抢炉', 'focus': 'conflict'},
                ],
              },
            ],
            'critic_verdict': {'status': 'PASS', 'summary': '铁律保真且试戏成立'},
          },
        ),
      ),
    );

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pumpAndSettle();

    expect(find.text('《我的武器都是规则系》立项蓝图终稿'), findsOneWidget);
    expect(find.text('批准并一键入库'), findsOneWidget);
    // Input bar stays completely unblocked for direct feedback messages
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text('《我的武器都是规则系》立项蓝图终稿'));
    await tester.pumpAndSettle();

    expect(find.text('2. 用户核心铁律（最高优先级 · 绝不妥协削弱）'), findsOneWidget);
    expect(find.textContaining('无视修为境界差'), findsOneWidget);
    expect(find.text('批准并一键入库 PlotPilot'), findsOneWidget);
    expect(find.text('返回对话微调'), findsOneWidget);
  });

  testWidgets('Ask waiting state hides typing placeholder & caret without truncating blocks, switch clears ask, cancel preserves planCard, and openRightDrawer refreshes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var refreshCount = 0;
    final gw = _FakeRefreshGateway(onFetch: () {
      refreshCount++;
    });
    final c = CangjieController(liveGateway: gw, enableLiveRuntime: false);
    addTearDown(c.dispose);
    c.runtimeStatus = const RuntimeStatus(
      phase: 'ready',
      ready: true,
      plotpilotReady: true,
      dshReady: true,
      plotpilotUrl: 'http://127.0.0.1:8005',
      dshUrl: 'http://127.0.0.1:3080',
      launchMode: 'tawcroot',
      progress: 1.0,
      message: 'ready',
    );
    c.heartbeat.totalSteps = 0; // Verify zero-step guard in RightDrawer

    c.activeConversation.messages.add(
      ChatMessage(
        id: 'a_ask_wait',
        role: MessageRole.assistant,
        blocks: [
          AnswerBlock.paragraph('请先拍板世界观分支：'),
          AnswerBlock.divider(),
        ],
        planCard: PlanCardAttachment(
          planId: 'plan_keep',
          planHash: 'hash_keep',
          novelId: c.activeNovelId,
          title: '《待定书》立项终稿',
          summary: '保留卡片测试',
          draftJson: {'novel_id': c.activeNovelId},
        ),
        isTyping: true,
        streamedChars: 999999,
      ),
    );
    c.openAskCard([
      AskQuestionItem(
        id: 'q1',
        prompt: '主角开局身份？',
        options: const [MapEntry('A', '散修'), MapEntry('B', '账房')],
      ),
    ]);

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // While waiting on ask card, '正在推演 ' placeholder MUST be hidden and paragraph + divider stay visible
    expect(find.text('请先拍板世界观分支：'), findsOneWidget);
    expect(find.textContaining('正在推演'), findsNothing);

    // Opening right drawer must immediately trigger PlotPilot refresh & tolerate totalSteps == 0
    c.openRightDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(refreshCount, greaterThanOrEqualTo(1));

    // Cancelling active turn preserves planCard and dismisses ask card
    await c.cancelActiveTurn();
    await tester.pump();
    expect(c.askCardVisible, isFalse);
    expect(c.activeConversation.messages.last.planCard?.planId, 'plan_keep');

    // Switching conversations clears any open ask card
    c.openAskCard([
      AskQuestionItem(
        id: 'q2',
        prompt: '切换清理测试',
        options: const [MapEntry('A', '选项一')],
      ),
    ]);
    c.createNewConversation();
    await tester.pump();
    expect(c.askCardVisible, isFalse);
  });

  testWidgets(
      'App resume reconnects DSH and refreshes PlotPilot without aborting active turn',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    var fetchCount = 0;
    var connectCount = 0;
    final fake = _FakeRefreshGateway(
      onFetch: () => fetchCount++,
      onConnect: () => connectCount++,
    );
    final c = CangjieController(enableLiveRuntime: false, liveGateway: fake);
    addTearDown(c.dispose);
    c.runtimeStatus = _FakeRefreshGateway._readyStatus;
    c.isSending = true;

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pump();

    final beforeFetch = fetchCount;
    final beforeConnect = connectCount;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(connectCount, greaterThan(beforeConnect));
    expect(fetchCount, greaterThan(beforeFetch));
    expect(c.isSending, isTrue);
  });

  testWidgets(
      'Short viewport empty state never overflows, model pill keeps width, and deleteNovel/deleteConversation keep invariants',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    SharedPreferences.setMockInitialValues({});
    final c = CangjieController(enableLiveRuntime: false);
    addTearDown(c.dispose);
    c.updateProviderField('deepseek', apiKey: 'sk-test-real');
    c.routing.chatModel = 'deepseek-flash';

    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pumpAndSettle();

    expect(find.text('deepseek-flash'), findsOneWidget);
    final pillRect = tester.getRect(find.text('deepseek-flash'));
    expect(pillRect.width, greaterThan(80));

    // Delete last conversation keeps one fresh conversation
    final nid = c.activeNovelId;
    final cid = c.activeConvId;
    await c.deleteConversation(nid, cid);
    expect(c.activeNovel.conversations, isNotEmpty);

    // Delete last novel falls back to a clean default novel
    await c.deleteNovel(nid);
    expect(c.novels, isNotEmpty);
    expect(c.activeNovel.conversations, isNotEmpty);

    // Avatar glyph skips bracket tags like [待定]（暂代《...》）
    final pendingNovel = NovelProject(
      id: 'n_pending',
      title: '[待定]（暂代《天债契录》）',
      genre: '规则怪谈',
      subtitle: '',
      gradientStart: const Color(0xFF111111),
      gradientEnd: const Color(0xFF222222),
    );
    expect(pendingNovel.markChar, '天');
  });

  testWidgets(
      'Thinking trace toggles open while streaming and tool output is capped inside scrollable pane',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final c = CangjieController(enableLiveRuntime: false);
    addTearDown(c.dispose);
    final thinkTrace = TraceEntry(
      id: 't_live_think',
      kind: TraceKind.thinking,
      title: '思考',
      excerpt: '推演开头',
      thinkContent: '第一行思考\n第二行思考',
      isOpen: false,
      isStreaming: true,
    );
    final longOutput = List.generate(30, (i) => '输出第 ${i + 1} 行数据').join('\n');
    final toolTrace = TraceEntry(
      id: 't_long_tool',
      kind: TraceKind.tool,
      title: 'pp_read_chapter',
      excerpt: '{"novel_id":"n1"}',
      toolInput: '{"novel_id":"n1"}',
      toolOutput: longOutput,
      isOpen: false,
      isStreaming: false,
    );
    c.activeConversation.messages.add(ChatMessage(
      id: 'm_stream_toggle',
      role: MessageRole.assistant,
      segments: [
        ChatSegment(traces: [thinkTrace, toolTrace]),
      ],
      traces: [thinkTrace, toolTrace],
      isTyping: true,
    ));
    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));

    // Tap thinking row while streaming — must open and stay open even if message/trace instances rebuild.
    await tester.tap(find.text('思考'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final rebuiltThink = TraceEntry(
      id: 't_live_think',
      kind: TraceKind.thinking,
      title: '思考',
      excerpt: '推演更新',
      thinkContent: '第一行思考\n第二行思考\n第三行流式追加',
      isOpen: false,
      isStreaming: true,
    );
    final msgIdx = c.activeConversation.messages.length - 1;
    c.activeConversation.messages[msgIdx] = ChatMessage(
      id: 'm_stream_toggle',
      role: MessageRole.assistant,
      segments: [
        ChatSegment(traces: [rebuiltThink, toolTrace]),
      ],
      traces: [rebuiltThink, toolTrace],
      isTyping: true,
    );
    // Toggling via controller mirrors live streaming updates using authoritative open-state tracking.
    c.toggleTraceOpen(c.activeConversation.messages[msgIdx], 't_live_think');
    c.toggleTraceOpen(c.activeConversation.messages[msgIdx], 't_live_think');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('第一行思考\n第二行思考\n第三行流式追加'), findsOneWidget);

    // Open tool row and verify output sits inside a capped scrollable box (< 220px tall for 30 lines).
    await tester.tap(find.text('pp_read_chapter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final outTextFinder = find.textContaining('输出第 1 行数据');
    expect(outTextFinder, findsOneWidget);
    final scrollAncestor = find.ancestor(
      of: outTextFinder,
      matching: find.byType(SingleChildScrollView),
    );
    expect(scrollAncestor, findsWidgets);
    final paneBox = tester.getSize(scrollAncestor.first);
    expect(paneBox.height, lessThan(220.0));
  });

  _registerWave4Tests();
}

class _FakeRefreshGateway extends LiveCangjieGateway {
  final VoidCallback onFetch;
  final VoidCallback? onConnect;
  _FakeRefreshGateway({required this.onFetch, this.onConnect}) : super();

  static const _readyStatus = RuntimeStatus(
    phase: 'ready',
    ready: true,
    plotpilotReady: true,
    dshReady: true,
    plotpilotUrl: 'http://127.0.0.1:8005',
    dshUrl: 'http://127.0.0.1:3080',
    launchMode: 'tawcroot',
    progress: 1.0,
    message: 'ready',
  );

  @override
  Future<RuntimeStatus> ensureStarted() async => _readyStatus;

  @override
  Future<RuntimeStatus> getRuntimeStatus() async => _readyStatus;

  @override
  Future<bool> ensureDshConnected() async {
    onConnect?.call();
    return true;
  }

  @override
  Future<LiveNovelSnapshot> fetchNovelSnapshot(String novelId) async {
    onFetch();
    return const LiveNovelSnapshot(
      chapters: [],
      characters: [],
      worldDimensions: [],
      storylines: [],
      foreshadows: [],
      triples: [],
      breakpoints: [],
      snapshots: [],
      autopilotStatus: 'idle',
      needsReview: false,
      activeChapterNumber: 1,
      plotPilotCacheHitRate: 0.0,
    );
  }
}

void _registerWave4Tests() {
  test('detectSettingChangeRisk flags timeline, character, and fact edits', () {
    SharedPreferences.setMockInitialValues({});
    final c = CangjieController(enableLiveRuntime: false);
    c.characters.add(const CharacterProfile(
      id: 'c1',
      name: '顾砚',
      roleSummary: '主角',
      tags: [],
      c1: Color(0xFF000000),
      c2: Color(0xFF333333),
      voiceStyle: '冷静',
      psycheState: '克制',
      povBoundary: '限知',
    ));
    expect(c.detectSettingChangeRisk('三年前他来到灰塔。', '七年前他来到灰塔。'), isTrue);
    expect(c.detectSettingChangeRisk('他推门进屋。', '顾砚推门进屋。'), isTrue);
    expect(c.detectSettingChangeRisk('灯光微微晃动。', '昏黄的灯火轻轻晃动。'), isFalse);
    c.dispose();
  });

  testWidgets('Long 12k thinking uses chunked list and shows translate button when finished',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final c = CangjieController(enableLiveRuntime: false);
    final longThink = List.generate(180, (i) => 'Step $i: evaluate plot tension and character hook.').join('\n');
    c.activeConversation.messages.add(ChatMessage(
      id: 'm_long_think',
      role: MessageRole.assistant,
      traces: [
        TraceEntry(
          id: 't_long',
          kind: TraceKind.thinking,
          title: '思考',
          excerpt: 'Step 0: evaluate plot tension…',
          thinkContent: longThink,
          isOpen: true,
          isStreaming: false,
        ),
      ],
    ));
    await tester.pumpWidget(MaterialApp(home: HomeShell(controller: c)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('译为中文'), findsOneWidget);
    expect(find.byType(ListView), findsWidgets);
    c.dispose();
  });
}
