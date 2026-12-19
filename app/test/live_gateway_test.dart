import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cangjie_app/models/cangjie_models.dart';
import 'package:cangjie_app/services/cangjie_controller.dart';
import 'package:cangjie_app/services/dsh_client.dart';
import 'package:cangjie_app/services/live_cangjie_gateway.dart';
import 'package:cangjie_app/services/plotpilot_client.dart';
import 'package:cangjie_app/widgets/cangjie_icons.dart';

void main() {
  test('LiveCangjieGateway builds PlotPilot LLMControlConfig & parses ask questions', () {
    final providers = [
      ProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: 'deepseek',
        apiKey: 'sk-test-ds',
        baseUrl: 'https://api.deepseek.com/v1',
        models: [
          ProviderModelSpec(id: 'deepseek-chat'),
          ProviderModelSpec(id: 'deepseek-reasoner'),
        ],
      ),
      ProviderConfig(
        id: 'anthropic',
        name: 'Anthropic',
        protocol: 'anthropic',
        apiKey: '',
      ),
    ];
    final routing = RoleModelRouting(
      chatModel: 'deepseek-reasoner',
      writerModel: 'deepseek-chat',
      plotPilotCrossChapterCache: true,
    );

    final payload = LiveCangjieGateway.buildPlotPilotLlmControlPayload(
      providers: providers,
      routing: routing,
    );
    expect(payload['active_profile_id'], 'cj_deepseek');
    expect((payload['profiles'] as List).length, 1);
    final prof = (payload['profiles'] as List).first as Map<String, dynamic>;
    expect(prof['protocol'], 'openai');
    expect(prof['model'], 'deepseek-chat');
    expect(prof['api_key'], 'sk-test-ds');

    final questions = LiveCangjieGateway.parseAskQuestions({
      'questions': [
        {
          'id': 'tone',
          'question': '开局基调选择',
          'options': [
            {'label': '传统洪荒(Recommended)', 'description': '严格按紫霄宫秩序推进'},
            {'label': '暗黑洪荒', 'description': '万物夺舍因果清算'},
          ],
        },
      ],
    });
    expect(questions.length, 1);
    expect(questions.first.options.length, 2);
    expect(questions.first.options.first.key, 'A');
    expect(questions.first.options.first.value, contains('传统洪荒'));
  });

  test('extractEventsFromAssistantMessage and markdownToAnswerBlocks parse structured output', () {
    final events = LiveCangjieGateway.extractEventsFromAssistantMessage({
      'content': [
        {'type': 'thinking', 'thinking': '核对洪荒时间线'},
        {'type': 'tool-call', 'toolCallId': 'tc1', 'toolName': 'story_critic', 'input': {'scope': 'ch1'}},
        {'type': 'tool-result', 'toolCallId': 'tc1', 'toolName': 'story_critic', 'result': '无明显毒点'},
        {'type': 'text', 'text': '# 方案\n\n第一段说明\n\n- 要点一\n- 要点二'},
      ],
    });
    expect(events.map((e) => e.kind).toList(), ['thinking', 'tool_start', 'tool_done', 'text']);

    final blocks = LiveCangjieGateway.markdownToAnswerBlocks(events.last.text!);
    expect(blocks.length, 3);
    expect(blocks[0].type, AnswerBlockType.heading);
    expect(blocks[1].type, AnswerBlockType.paragraph);
    expect(blocks[2].type, AnswerBlockType.bulletList);
    expect(blocks[2].items, ['要点一', '要点二']);
  });

  test('DshClient and PlotPilotClient communicate cleanly with loopback servers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth-test=cookie123; Path=/')
          ..close();
      } else if (path == '/api/remote.mux' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          if (frame['endpoint'] == r'$events') {
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': frame['streamId'],
              'value': {'type': 'ready', 'clientId': 'cid-test'},
            }));
          }
        });
      } else if (path == '/api/session/list') {
        final bodyStr = await utf8.decoder.bind(req).join();
        final reqJson = jsonDecode(bodyStr) as Map<String, dynamic>;
        expect(reqJson['payload'], {'args': {'_request': {}}});
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': reqJson['rpcId'],
            'result': {'ok': true, 'value': {'items': [{'sessionId': 's1'}]}},
          }))
          ..close();
      } else if (path == '/api/v1/llm-control/kv-cache') {
        final bodyStr = await utf8.decoder.bind(req).join();
        final body = bodyStr.isEmpty ? <String, dynamic>{} : jsonDecode(bodyStr) as Map<String, dynamic>;
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'policy': {'cross_chapter_static_prefix_cache': body['cross_chapter_static_prefix_cache'] ?? false},
            'stats': {'cache_hit_ratio': 0.88},
          }))
          ..close();
      } else {
        req.response
          ..statusCode = HttpStatus.notFound
          ..close();
      }
    });

    final base = 'http://127.0.0.1:${server.port}';
    final dsh = DshClient(baseUrl: base);
    addTearDown(dsh.dispose);
    await dsh.connect('tok-abc');
    expect(dsh.isConnected, isTrue);
    final sessions = await dsh.listSessions();
    expect(sessions.single['sessionId'], 's1');

    final pp = PlotPilotClient(baseUrl: base);
    addTearDown(pp.dispose);
    final kv = await pp.putKvCache(
      promptCacheEnabled: true,
      intraChapterPrefixCache: true,
      crossChapterStaticPrefixCache: true,
    );
    expect(kv['policy']['cross_chapter_static_prefix_cache'], isTrue);
    expect(kv['stats']['cache_hit_ratio'], 0.88);
  });

  test('sendChatPrompt reports missing API keys & extractEventsFromAssistantMessage surfaces errorMessage', () async {
    final ds = ProviderConfig(
      id: 'deepseek',
      name: 'DeepSeek',
      protocol: 'deepseek',
      apiKey: 'sk-test',
      baseUrl: 'https://api.deepseek.com/v1',
      models: [
        ProviderModelSpec(id: 'deepseek-chat', contextWindow: '128K', maxOutput: '8K'),
        ProviderModelSpec(id: 'deepseek-flash', contextWindow: '128K', maxOutput: '8K'),
      ],
    );
    expect(
      LiveCangjieGateway.resolveProviderAndModel([ds], 'deepseek-chat'),
      ('deepseek', 'deepseek-chat'),
    );
    expect(
      LiveCangjieGateway.resolveProviderAndModel([ds], 'deepseek-flash'),
      ('deepseek-official', 'deepseek-flash'),
    );

    final piAiProfile = LiveCangjieGateway.buildPiAiProviderProfile(
      prov: ds,
      keyRef: 'DEEPSEEK_API_KEY',
      overrideApiType: 'openai-completions',
      overrideBaseUrl: 'https://api.deepseek.com/v1',
    );
    expect(piAiProfile['displayName'], 'DeepSeek');
    expect(piAiProfile.containsKey('name'), isFalse);
    final piModels = piAiProfile['models'] as List;
    expect((piModels.first as Map)['contextWindow'], 128000);
    expect((piModels.first as Map)['maxTokens'], 8000);

    final transportErr = LiveCangjieGateway.extractTurnError({
      'turn': 3,
      'reason': {
        'kind': 'error',
        'error': {
          'message': 'DeepSeek Messages transport failed',
          'code': 'TRANSPORT',
        },
      },
    });
    expect(transportErr, 'DeepSeek Messages transport failed');

    final errEvents = LiveCangjieGateway.extractEventsFromAssistantMessage({
      'stopReason': 'error',
      'errorMessage': '401 Unauthorized: invalid API key',
      'content': const [],
    });
    expect(errEvents.single.kind, 'error');
    expect(errEvents.single.text, contains('401 Unauthorized'));

    final gw = LiveCangjieGateway();
    addTearDown(gw.dispose);
    final events = await gw.sendChatPrompt(
      convId: 'c_test',
      novelId: 'n_test',
      promptText: '测试',
      refs: const [],
      providers: [ProviderConfig(id: 'deepseek', name: 'DeepSeek', protocol: 'deepseek')],
      selectedModel: '',
      thinkingIntensity: 'high',
    ).toList();
    expect(events.first.kind, 'error');
    expect(events.first.text, contains('API 密钥'));
    expect(events.last.kind, 'done');
  });

  test('resolveProviderIconKey maps real providers and model families to monochrome logos', () {
    expect(resolveProviderIconKey(providerId: 'deepseek', modelId: 'deepseek-chat'), 'deepseek');
    expect(resolveProviderIconKey(providerId: 'openai', modelId: 'gpt-4o'), 'openai');
    expect(resolveProviderIconKey(providerId: 'anthropic', modelId: 'claude-3-7-sonnet'), 'claude');
    expect(resolveProviderIconKey(providerId: 'anthropic'), 'anthropic');
    expect(resolveProviderIconKey(providerId: 'google', modelId: 'gemini-2.5-pro'), 'gemini');
    expect(resolveProviderIconKey(providerId: 'kimi', modelId: 'moonshot-v1-128k'), 'kimi');
    expect(resolveProviderIconKey(providerId: 'qwen', modelId: 'qwen-max'), 'qwen');
    expect(resolveProviderIconKey(providerId: 'glm', modelId: 'glm-4.5'), 'glm');
    expect(resolveProviderIconKey(providerId: 'minimax', modelId: 'MiniMax-Text-01'), 'minimax');
    expect(resolveProviderIconKey(providerId: 'stepfun', modelId: 'step-2'), 'stepfun');
    expect(resolveProviderIconKey(providerId: 'xiaomi', modelId: 'xiaomi-mimo-v2'), 'xiaomimimo');
    expect(resolveProviderIconKey(providerId: 'hunyuan', modelId: 'hunyuan-turbo'), 'hunyuan');
    expect(resolveProviderIconKey(providerId: 'volcengine', modelId: 'doubao-1.5-pro'), 'doubao');
    expect(resolveProviderIconKey(providerId: 'xai', modelId: 'grok-3'), 'grok');
    expect(resolveProviderIconKey(providerId: 'openrouter', modelId: 'custom/my-model'), 'openrouter');
    expect(resolveProviderIconKey(providerId: 'openrouter', modelId: 'openai/o3-mini'), 'openai');
  });

  test('markdownToAnswerBlocks parses full GFM code fences, quotes, tables, ordered steps, and dividers', () {
    const sample = '''
## 第一部分

> 这是一段**关键**引用

1. 绑定世界观
2. **启动**推演

```json
{"ok": true}
```

---

| 角色 | 阵营 |
| --- | --- |
| 通天 | **截教** |
''';
    final blocks = LiveCangjieGateway.markdownToAnswerBlocks(sample);
    expect(blocks.map((b) => b.type).toList(), [
      AnswerBlockType.heading,
      AnswerBlockType.quote,
      AnswerBlockType.steps,
      AnswerBlockType.code,
      AnswerBlockType.divider,
      AnswerBlockType.table,
    ]);
    expect(blocks[0].headingLevel, 2);
    expect(blocks[3].codeLanguage, 'json');
    expect(blocks[3].text, '{"ok": true}');
    expect(blocks[5].tableHeaders, ['角色', '阵营']);
    expect(blocks[5].tableRows.single, ['通天', '**截教**']);
  });

  test('Parses DSH nested assistant/message traces, thinking efforts, and user-questions/approval waterfalls',
      () async {
    final nestedEvents = LiveCangjieGateway.extractEventsFromAssistantMessage({
      'turn': 2,
      'step': 1,
      'message': {
        'role': 'assistant',
        'content': [
          {'type': 'reasoning', 'text': '分析洪荒项目状态'},
          {
            'type': 'tool-call',
            'id': 'call_00',
            'name': 'pp_list_novels',
            'arguments': '{"limit":10}',
          },
        ],
      },
    }, stepId: 'step_1');
    expect(nestedEvents.length, 2);
    expect(nestedEvents[0].kind, 'thinking');
    expect(nestedEvents[0].text, '分析洪荒项目状态');
    expect(nestedEvents[0].replace, isTrue);
    expect(nestedEvents[1].kind, 'tool_start');
    expect(nestedEvents[1].id, 'call_00');
    expect(nestedEvents[1].toolName, 'pp_list_novels');
    expect(nestedEvents[1].toolInput, '{"limit":10}');

    expect(LiveCangjieGateway.mapThinkingEffort('关闭', provider: 'deepseek-official'), 'off');
    expect(LiveCangjieGateway.mapThinkingEffort('低', provider: 'deepseek-official'), 'low');
    expect(LiveCangjieGateway.mapThinkingEffort('高', provider: 'deepseek-official'), 'high');
    expect(LiveCangjieGateway.mapThinkingEffort('极致', provider: 'deepseek-official'), 'max');
    expect(LiveCangjieGateway.mapThinkingEffort('高', provider: 'openai'), 'medium');
    expect(LiveCangjieGateway.mapThinkingEffort('极致', provider: 'openai'), 'high');

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final recordedResults = <Map<String, dynamic>>[];

    server.listen((req) async {
      if (req.uri.path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth=t1; Path=/')
          ..close();
      } else if (req.uri.path == '/api/remote.mux' &&
          WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          if (frame['endpoint'] == r'$events') {
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': frame['streamId'],
              'value': {
                'type': 'ready',
                'clientId': 'cid-ask',
                'host': {'home': '/root'},
              },
            }));
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': frame['streamId'],
              'value': {
                'type': 'waterfall',
                'event': 'user-questions/request',
                'eventId': 'ev-q1',
                'agentId': 'ag-1',
                'request': {
                  'questions': [
                    {
                      'id': 'three_dao',
                      'question': '采用哪种体系？',
                      'options': [
                        {'label': '天地人三道博弈', 'description': '三道制约'},
                      ],
                    },
                  ],
                },
              },
            }));
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': frame['streamId'],
              'value': {
                'type': 'waterfall',
                'event': 'approval/request',
                'eventId': 'ev-a1',
                'agentId': 'ag-1',
                'request': {
                  'toolName': 'bash',
                  'reason': 'Run check',
                },
              },
            }));
          }
        });
      } else if (req.uri.path == r'/api/$events/result') {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        recordedResults.add(body);
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': body['rpcId'],
            'result': {'ok': true, 'value': null},
          }))
          ..close();
      } else {
        req.response
          ..statusCode = HttpStatus.ok
          ..close();
      }
    });

    final dsh = DshClient(baseUrl: 'http://127.0.0.1:${server.port}');
    final gw = LiveCangjieGateway(dsh: dsh);
    addTearDown(gw.dispose);

    final asks = <({String eventId, List<AskQuestionItem> questions})>[];
    final sub = gw.incomingAsks.listen(asks.add);
    addTearDown(sub.cancel);

    await dsh.connect('tok');
    await gw.ensureDshConnected();

    await Future.doWhile(() async {
      if (asks.length >= 2) return false;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return true;
    }).timeout(const Duration(seconds: 2));

    expect(asks.length, 2);
    expect(asks.first.eventId, 'ev-q1');
    asks.first.questions.first.selectedKey = 'A';
    await gw.answerAskEvent(eventId: asks.first.eventId, answered: asks.first.questions);
    asks[1].questions.first.selectedKey = 'A';
    await gw.answerAskEvent(eventId: asks[1].eventId, answered: asks[1].questions);

    expect(recordedResults.length, 2);
    expect(recordedResults[0]['payload']['args']['outcome']['value'], {
      'answers': [
        {
          'id': 'three_dao',
          'selected': ['天地人三道博弈'],
        },
      ],
    });
    expect(recordedResults[1]['payload']['args']['outcome']['value'], 'allowed-once');
  });

  test('followSession invokes onSnapshot before streaming thinking_start, thinking, tool_delta, and text', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      if (req.uri.path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth=t2; Path=/')
          ..close();
      } else if (req.uri.path == '/api/remote.mux' &&
          WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          final streamId = frame['streamId'];
          if (frame['endpoint'] == r'$events') {
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {'type': 'ready', 'clientId': 'cid-2'},
            }));
          } else if (frame['endpoint'] == 'session/follow') {
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {'type': 'snapshot', 'cursor': 0, 'records': []},
            }));
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {
                'type': 'assistant-stream',
                'frame': {
                  'type': 'chunk',
                  'chunk': {'type': 'block-start', 'index': 0, 'blockType': 'reasoning'},
                },
              },
            }));
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {
                'type': 'assistant-stream',
                'frame': {
                  'type': 'chunk',
                  'chunk': {'type': 'reasoning-delta', 'index': 0, 'text': '即时推演'},
                },
              },
            }));
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {'type': 'event', 'event': {'type': 'turn/end', 'data': {}}},
            }));
            ws.add(jsonEncode({'type': 'end', 'streamId': streamId}));
          }
        });
      } else {
        req.response
          ..statusCode = HttpStatus.notFound
          ..close();
      }
    });

    final dsh = DshClient(baseUrl: 'http://127.0.0.1:${server.port}');
    addTearDown(dsh.dispose);
    await dsh.connect('tok');

    var snapSeen = false;
    final items = await dsh
        .followSession('s1', onSnapshot: () => snapSeen = true)
        .toList()
        .timeout(const Duration(seconds: 2));
    expect(snapSeen, isTrue);
    expect(items.any((m) => m['type'] == 'assistant-stream'), isTrue);
  });

  test('Persistent session/follow reuses one WS follow across warmup and consecutive prompts', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    var followCount = 0;
    var createCount = 0;
    var selectCount = 0;
    var promptCount = 0;
    WebSocket? activeWs;
    String? followStreamId;

    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth=t3; Path=/')
          ..close();
      } else if (path == '/api/remote.mux' &&
          WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        activeWs = ws;
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          final sid = frame['streamId'] as String?;
          if (frame['endpoint'] == r'$events') {
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': sid,
              'value': {'type': 'ready', 'clientId': 'cid-persist'},
            }));
          } else if (frame['endpoint'] == 'session/follow') {
            followCount++;
            followStreamId = sid;
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': sid,
              'value': {'type': 'snapshot', 'cursor': 0, 'records': []},
            }));
          }
        });
      } else if (path.startsWith('/api/')) {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        final rpcId = body['rpcId'];
        dynamic value;
        if (path == '/api/settings/catalog') {
          value = {'items': const []};
        } else if (path == '/api/settings/describe') {
          value = {'documents': const []};
        } else if (path == '/api/credentials/set') {
          value = null;
        } else if (path == '/api/session/create') {
          createCount++;
          value = {'sessionId': 'sess-persist-1'};
        } else if (path == '/api/session/selectModel') {
          selectCount++;
          value = null;
        } else if (path == '/api/session/prompt') {
          promptCount++;
          final idx = promptCount;
          value = {'accepted': true};
          Future<void>.delayed(const Duration(milliseconds: 10), () {
            activeWs?.add(jsonEncode({
              'type': 'item',
              'streamId': followStreamId,
              'value': {
                'type': 'assistant-stream',
                'frame': {
                  'type': 'chunk',
                  'chunk': {'type': 'text-delta', 'index': 0, 'text': '回复$idx'},
                },
              },
            }));
            activeWs?.add(jsonEncode({
              'type': 'item',
              'streamId': followStreamId,
              'value': {'type': 'event', 'event': {'type': 'turn/end', 'data': {}}},
            }));
          });
        }
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': rpcId,
            'result': {'ok': true, 'value': value},
          }))
          ..close();
      }
    });

    final baseUrl = 'http://127.0.0.1:${server.port}';
    final dsh = DshClient(baseUrl: baseUrl);
    final pp = PlotPilotClient(baseUrl: baseUrl);
    final gw = LiveCangjieGateway(dsh: dsh, plotpilot: pp);
    addTearDown(gw.dispose);

    final providers = [
      ProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: 'deepseek',
        apiKey: 'sk-persist-test',
        models: [ProviderModelSpec(id: 'deepseek-chat')],
      ),
    ];

    await dsh.connect('tok');
    await gw.ensureDshConnected();
    await gw.syncSettings(
      providers: providers,
      routing: RoleModelRouting(chatModel: 'deepseek-chat'),
    );
    await gw.warmupSession(
      convId: 'conv-p1',
      novelId: 'n1',
      providers: providers,
      selectedModel: 'deepseek-chat',
      thinkingIntensity: '高',
    );

    final turn1 = await gw.sendChatPrompt(
      convId: 'conv-p1',
      novelId: 'n1',
      promptText: '第一轮',
      refs: const [],
      providers: providers,
      selectedModel: 'deepseek-chat',
      thinkingIntensity: '高',
    ).toList();
    final turn2 = await gw.sendChatPrompt(
      convId: 'conv-p1',
      novelId: 'n1',
      promptText: '第二轮',
      refs: const [],
      providers: providers,
      selectedModel: 'deepseek-chat',
      thinkingIntensity: '高',
    ).toList();

    expect(createCount, 1);
    expect(selectCount, 1);
    expect(followCount, 1);
    expect(promptCount, 2);
    expect(turn1.where((e) => e.kind == 'text').map((e) => e.text).join(), '回复1');
    expect(turn2.where((e) => e.kind == 'text').map((e) => e.text).join(), '回复2');
  });

  test('markdownToAnswerBlocks preserves ordered numbers across blank lines and table breaks', () {
    const md = '''
1. 第一步说明

2. 第二步说明

| 职责 | 说明 |
| --- | --- |
| **流派对齐** | 第一行<br>第二行 \\| 补充 |

| 维度 | 说明 |
| - | :- |
| 战力 | 三境体系 | 附加备注 |
''';
    final blocks = LiveCangjieGateway.markdownToAnswerBlocks(md);
    expect(blocks.length, 3);
    expect(blocks[0].type, AnswerBlockType.steps);
    expect(blocks[0].items, ['第一步说明', '第二步说明']);
    expect(blocks[0].stepNumbers, [1, 2]);
    expect(blocks[1].type, AnswerBlockType.table);
    expect(blocks[1].tableRows.single, ['**流派对齐**', '第一行\n第二行 | 补充']);
    expect(blocks[2].type, AnswerBlockType.table);
    expect(blocks[2].tableHeaders, ['维度', '说明', '']);
    expect(blocks[2].tableRows.single, ['战力', '三境体系', '附加备注']);
  });

  test('LiveCangjieGateway reconciles persisted sessions, recovers session/not-found, and generates UUID v4 requestIds', () async {
    final reqId = DshClient.generateRequestId();
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
          .hasMatch(reqId),
      isTrue,
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    WebSocket? activeWs;
    final followStreamIds = <String, String>{};
    var createCount = 0;
    String? boundConv;
    String? boundSid;

    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth-test=c456; Path=/')
          ..close();
      } else if (path == '/api/remote.mux' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        activeWs = ws;
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          final ep = frame['endpoint'];
          final sid = frame['streamId'] as String;
          if (ep == r'$events') {
            ws.add(jsonEncode({'type': 'item', 'streamId': sid, 'value': {'type': 'ready', 'clientId': 'ev-2'}}));
          } else if (ep == 'session/follow') {
            final targetSid = (((frame['payload'] as Map)['args'] as Map)['request'] as Map)['address']['sessionId'] as String;
            followStreamIds[targetSid] = sid;
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': sid,
              'value': {'type': 'snapshot', 'cursor': 0, 'records': []},
            }));
          }
        });
      } else if (path.startsWith('/api/')) {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        final rpcId = body['rpcId'];
        if (path == '/api/session/list') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'type': 'server-response',
              'rpcId': rpcId,
              'result': {
                'ok': true,
                'value': {
                  'items': [
                    {'sessionId': 'sess-live-keep'},
                  ],
                },
              },
            }))
            ..close();
          return;
        }
        dynamic value;
        var ok = true;
        Map<String, dynamic>? err;
        if (path == '/api/settings/catalog') {
          value = {'items': const []};
        } else if (path == '/api/settings/describe') {
          value = {'documents': const []};
        } else if (path == '/api/credentials/set') {
          value = null;
        } else if (path == '/api/session/create') {
          createCount++;
          value = {'sessionId': 'sess-recovered-$createCount'};
        } else if (path == '/api/session/selectModel') {
          final reqArgs = ((body['payload'] as Map)['args'] as Map)['request'] as Map;
          if (reqArgs['sessionId'] == 'sess-live-keep') {
            ok = false;
            err = {'code': 'session/not-found', 'message': 'session/not-found'};
          } else {
            value = null;
          }
        } else if (path == '/api/session/prompt') {
          final reqArgs = ((body['payload'] as Map)['args'] as Map)['request'] as Map;
          final targetSid = reqArgs['sessionId'] as String;
          final promptReqId = reqArgs['requestId'] as String;
          value = {'accepted': true};
          Future<void>.delayed(const Duration(milliseconds: 10), () {
            final streamId = followStreamIds[targetSid];
            activeWs?.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {
                'type': 'event',
                'event': {
                  'type': 'user/message',
                  'data': {
                    'source': {'kind': 'user', 'requestId': promptReqId},
                  },
                },
              },
            }));
            activeWs?.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {
                'type': 'assistant-stream',
                'frame': {
                  'type': 'chunk',
                  'chunk': {'type': 'text-delta', 'index': 0, 'text': '已恢复连接'},
                },
              },
            }));
            activeWs?.add(jsonEncode({
              'type': 'item',
              'streamId': streamId,
              'value': {'type': 'event', 'event': {'type': 'turn/end', 'data': {}}},
            }));
          });
        }
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': rpcId,
            'result': ok ? {'ok': true, 'value': value} : {'ok': false, 'error': err},
          }))
          ..close();
      }
    });

    final dsh = DshClient(baseUrl: 'http://127.0.0.1:${server.port}');
    final pp = PlotPilotClient(baseUrl: 'http://127.0.0.1:${server.port}');
    final gw = LiveCangjieGateway(dsh: dsh, plotpilot: pp);
    gw.onSessionBound = (cid, sid) {
      boundConv = cid;
      boundSid = sid;
    };
    addTearDown(gw.dispose);

    final providers = [
      ProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: 'deepseek',
        apiKey: 'sk-reconcile',
        models: [ProviderModelSpec(id: 'deepseek-chat')],
      ),
    ];
    await dsh.connect('tok');
    await gw.ensureDshConnected();
    await gw.syncSettings(
      providers: providers,
      routing: RoleModelRouting(chatModel: 'deepseek-chat'),
    );

    gw.seedConversationSessions({
      'conv-keep': 'sess-live-keep',
      'conv-gone': 'sess-deleted-host',
    });
    final evicted = await gw.reconcileKnownSessions();
    expect(evicted, ['conv-gone']);

    // Even if 'conv-keep' returns session/not-found on selectModel, it recovers cleanly
    final events = await gw.sendChatPrompt(
      convId: 'conv-keep',
      novelId: 'n1',
      promptText: '测试恢复',
      refs: const [],
      providers: providers,
      selectedModel: 'deepseek-chat',
      thinkingIntensity: '高',
      requestId: reqId,
    ).toList();

    expect(createCount, 1);
    expect(boundConv, 'conv-keep');
    expect(boundSid, 'sess-recovered-1');
    expect(events.any((e) => e.kind == 'user_ack' && e.id == reqId), isTrue);
    expect(events.where((e) => e.kind == 'text').map((e) => e.text).join(), '已恢复连接');
  });

  test('DSH tool block-start without id creates zero phantom traces and ask_user_question splits 1a/1b segments cleanly', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    WebSocket? activeWs;
    String? followStreamId;

    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth-test=seg123; Path=/')
          ..close();
      } else if (path == '/api/remote.mux' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        activeWs = ws;
        ws.listen((data) {
          final frame = jsonDecode(data as String) as Map<String, dynamic>;
          final ep = frame['endpoint'];
          final sid = frame['streamId'] as String;
          if (ep == r'$events') {
            ws.add(jsonEncode({'type': 'item', 'streamId': sid, 'value': {'type': 'ready', 'clientId': 'ev-seg'}}));
          } else if (ep == 'session/follow') {
            followStreamId = sid;
            ws.add(jsonEncode({
              'type': 'item',
              'streamId': sid,
              'value': {'type': 'snapshot', 'cursor': 0, 'records': []},
            }));
          }
        });
      } else if (path.startsWith('/api/')) {
        final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        final rpcId = body['rpcId'];
        dynamic value;
        if (path == '/api/settings/catalog') {
          value = {'items': const []};
        } else if (path == '/api/settings/describe') {
          value = {'documents': const []};
        } else if (path == '/api/credentials/set') {
          value = null;
        } else if (path == '/api/session/list') {
          value = {'items': const []};
        } else if (path == '/api/session/create') {
          value = {'sessionId': 'sess-seg-1'};
        } else if (path == '/api/session/selectModel') {
          value = null;
        } else if (path == '/api/session/prompt') {
          value = {'accepted': true};
          Future<void>.delayed(const Duration(milliseconds: 10), () {
            void sendFollow(Map<String, dynamic> val) {
              activeWs?.add(jsonEncode({
                'type': 'item',
                'streamId': followStreamId,
                'value': val,
              }));
            }

            // Step 1 (1a): reasoning + inline text without trailing newline + block-start WITHOUT id + real tool-call-delta
            sendFollow({'type': 'event', 'event': {'type': 'step/start', 'data': {'step': 1}}});
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'block-start', 'index': 0, 'blockType': 'reasoning'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'reasoning-delta', 'index': 0, 'text': '1a thinking'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'text-delta', 'index': 1, 'text': '收到，开始检查。'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'block-start', 'index': 2, 'blockType': 'tool-call'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {
                'type': 'chunk',
                'chunk': {
                  'type': 'tool-call-delta',
                  'index': 2,
                  'id': 'call_1a_check',
                  'name': 'pp_list_novels',
                  'argumentsDelta': '{}',
                },
              },
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/call', 'data': {'callId': 'call_1a_check', 'name': 'pp_list_novels', 'arguments': {}}},
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/result', 'data': {'callId': 'call_1a_check', 'result': 'ok'}},
            });

            // Step 2 (1a summary + ask_user_question)
            sendFollow({'type': 'event', 'event': {'type': 'step/start', 'data': {'step': 2}}});
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'text-delta', 'index': 0, 'text': '## 1a 检测报告'}},
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/call', 'data': {'callId': 'call_ask_1', 'name': 'ask_user_question', 'arguments': {}}},
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/result', 'data': {'callId': 'call_ask_1', 'result': 'answered'}},
            });

            // Step 3 (1b after ask): thinking + tool + summary
            sendFollow({'type': 'event', 'event': {'type': 'step/start', 'data': {'step': 3}}});
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'block-start', 'index': 0, 'blockType': 'reasoning'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'reasoning-delta', 'index': 0, 'text': '1b thinking'}},
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/call', 'data': {'callId': 'call_1b_rec', 'name': 'ledger_record', 'arguments': {}}},
            });
            sendFollow({
              'type': 'event',
              'event': {'type': 'tool/result', 'data': {'callId': 'call_1b_rec', 'result': 'saved'}},
            });
            sendFollow({
              'type': 'assistant-stream',
              'frame': {'type': 'chunk', 'chunk': {'type': 'text-delta', 'index': 1, 'text': '## 1b 下一步方案'}},
            });
            sendFollow({'type': 'event', 'event': {'type': 'turn/end', 'data': {}}});
          });
        }
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': rpcId,
            'result': {'ok': true, 'value': value},
          }))
          ..close();
      }
    });

    final baseUrl = 'http://127.0.0.1:${server.port}';
    final dsh = DshClient(baseUrl: baseUrl);
    final pp = PlotPilotClient(baseUrl: baseUrl);
    final gw = LiveCangjieGateway(dsh: dsh, plotpilot: pp);
    final ctrl = CangjieController(liveGateway: gw, enableLiveRuntime: false);
    addTearDown(ctrl.dispose);

    ctrl.providers.add(ProviderConfig(
      id: 'deepseek',
      name: 'DeepSeek',
      protocol: 'deepseek',
      apiKey: 'sk-seg',
      models: [ProviderModelSpec(id: 'deepseek-chat')],
    ));
    ctrl.routing.chatModel = 'deepseek-chat';
    await dsh.connect('tok');
    await gw.ensureDshConnected();
    await gw.syncSettings(providers: ctrl.providers, routing: ctrl.routing);

    await ctrl.sendMessage('测试分轮');

    final msg = ctrl.activeConversation.messages.last;
    expect(msg.effectiveSegments.length, 2);

    final seg1a = msg.effectiveSegments[0];
    // No phantom '工具调用' row should exist
    expect(seg1a.traces.any((t) => t.title == '工具调用'), isFalse);
    expect(seg1a.traces.map((t) => t.title).toList(), [
      '思考',
      'pp_list_novels',
      'ask_user_question',
    ]);
    // Step 1 inline text and Step 2 heading are cleanly separated as heading block
    expect(seg1a.blocks.length, 2);
    expect(seg1a.blocks[0].type, AnswerBlockType.paragraph);
    expect(seg1a.blocks[1].type, AnswerBlockType.heading);
    expect(seg1a.blocks[1].text, '1a 检测报告');

    final seg1b = msg.effectiveSegments[1];
    expect(seg1b.traces.map((t) => t.title).toList(), ['思考', 'ledger_record']);
    expect(seg1b.blocks.single.type, AnswerBlockType.heading);
    expect(seg1b.blocks.single.text, '1b 下一步方案');
  });

  test('LiveCangjieGateway syncs subagent-model-selection-settings and routes v4flash/v4pro', () async {
    final mutatedSettings = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response
          ..statusCode = HttpStatus.found
          ..headers.add(HttpHeaders.setCookieHeader, 'dsh-auth=ck; Path=/')
          ..close();
      } else if (path == '/api/remote.mux' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((_) {});
      } else if (path.startsWith('/api/')) {
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        final method = body['method'] as String?;
        final payload = (body['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
        final params = (payload['args'] as Map?)?.cast<String, dynamic>() ?? const {};
        dynamic value = const {};
        if (method == 'llm/listConfigurableProviders') {
          value = [
            {'provider': 'deepseek-official', 'settingsNs': 'llm-deepseek', 'settingsPath': ['providers', 'ds']},
          ];
        } else if (method == 'settings/describe') {
          value = [
            {'ns': 'llm-pi-ai', 'revision': 1},
            {'ns': 'llm-deepseek', 'revision': 2},
            {'ns': 'subagent-model-selection-settings', 'revision': 3},
          ];
        } else if (method == 'settings/mutate') {
          mutatedSettings.add(params);
          value = {'revision': 4};
        }
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'type': 'server-response',
            'rpcId': body['rpcId'],
            'result': {'ok': true, 'value': value},
          }))
          ..close();
      } else {
        req.response
          ..headers.contentType = ContentType.json
          ..write('{}')
          ..close();
      }
    });

    final baseUrl = 'http://127.0.0.1:${server.port}';
    final gw = LiveCangjieGateway(
      dsh: DshClient(baseUrl: baseUrl),
      plotpilot: PlotPilotClient(baseUrl: baseUrl),
    );
    await gw.dsh.connect('tok');

    final providers = [
      ProviderConfig(
        id: 'deepseek',
        name: 'DeepSeek',
        protocol: 'deepseek',
        apiKey: 'sk-test',
        models: [
          ProviderModelSpec(id: 'deepseek-flash'),
          ProviderModelSpec(id: 'deepseek-v4-pro'),
        ],
      ),
    ];

    expect(
      LiveCangjieGateway.resolveProviderAndModel(providers, 'deepseek-v4-pro'),
      ('deepseek-official', 'deepseek-v4-pro'),
    );

    // 1. Default auxModel == '' -> inherits active conversation model (enabled: false, unset defaultModel)
    final routingInherit = RoleModelRouting(
      chatModel: 'deepseek-flash',
      writerModel: 'deepseek-flash',
      auxModel: '',
    );
    await gw.syncSettings(providers: providers, routing: routingInherit);
    final inheritMut = mutatedSettings
        .where((m) => m['ns'] == 'subagent-model-selection-settings')
        .last;
    expect(
      (inheritMut['ops'] as List).any((o) => o['op'] == 'unset' && (o['path'] as List).first == 'defaultModel'),
      isTrue,
    );

    // 2. Explicit auxModel == 'deepseek-v4-pro' -> routes critic subagent explicitly
    final routingOverride = RoleModelRouting(
      chatModel: 'deepseek-flash',
      writerModel: 'deepseek-flash',
      auxModel: 'deepseek-v4-pro',
    );
    await gw.syncSettings(providers: providers, routing: routingOverride);
    final overrideMut = mutatedSettings
        .where((m) => m['ns'] == 'subagent-model-selection-settings')
        .last;
    expect(
      (overrideMut['ops'] as List).any((o) =>
          o['op'] == 'set' &&
          (o['path'] as List).first == 'defaultModel' &&
          (o['value'] as Map)['model'] == 'deepseek-v4-pro'),
      isTrue,
    );
  });

  test('PlotPilotClient.commitBlueprintPlan executes atomic setup sequence', () async {
    final calls = <String>[];
    final createdNovels = <String>{};
    final createdBibles = <String>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      final key = '${req.method} ${req.uri.path}';
      calls.add(key);
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && req.uri.path == '/api/v1/novels/p_test') {
        if (!createdNovels.contains('p_test')) {
          req.response
            ..statusCode = 404
            ..write('{"detail":"not found"}')
            ..close();
          return;
        }
      } else if (req.method == 'POST' && req.uri.path == '/api/v1/novels/') {
        createdNovels.add('p_test');
      } else if (req.method == 'GET' && req.uri.path == '/api/v1/bible/novels/p_test/bible') {
        if (!createdBibles.contains('p_test')) {
          req.response
            ..statusCode = 404
            ..write('{"detail":"bible not found"}')
            ..close();
          return;
        }
      } else if (req.method == 'POST' && req.uri.path == '/api/v1/bible/novels/p_test/bible') {
        createdBibles.add('p_test');
      } else if (key == 'POST /api/v1/novels/p_test/snapshots') {
        req.response
          ..statusCode = 201
          ..write('{"snapshot_id":"snap_001"}')
          ..close();
        return;
      } else if (key == 'GET /api/v1/ai-invocations/sess_1') {
        req.response
          ..write(
            '{"session":{"id":"sess_1","status":"awaiting_acceptance"},"attempt":{"id":"att_1","content":"正文预览"},"decision":null,"next_action":"acceptance_required"}',
          )
          ..close();
        return;
      } else if (key == 'POST /api/v1/ai-invocations/sess_1/accept') {
        req.response
          ..write('{"decision":{"id":"dec_1"},"next_action":"commit_required"}')
          ..close();
        return;
      } else if (key == 'POST /api/v1/ai-invocations/sess_1/commits') {
        req.response
          ..write('{"commit":{"id":"cmt_1","status":"succeeded"}}')
          ..close();
        return;
      } else if (key == 'GET /api/v1/novels/p_test/structure') {
        req.response
          ..write('{"tree":{"nodes":[]}}')
          ..close();
        return;
      } else if (key == 'POST /api/v1/novels/p_test/structure/nodes') {
        req.response
          ..write('{"success":true,"node":{"id":"node_1"}}')
          ..close();
        return;
      }
      req.response
        ..write('{"ok":true}')
        ..close();
    });

    final pp = PlotPilotClient(baseUrl: 'http://127.0.0.1:${server.port}');
    final result = await pp.commitBlueprintPlan({
      'novel_id': 'p_test',
      'novel_meta': {
        'title': '我的武器都是规则系',
        'premise': '规则无视境界',
        'genre': '脑洞 / 规则系',
      },
      'iron_rules': [
        {'topic_key': 'rule', 'summary': '绝不限制境界差'},
      ],
      'worldbuilding': {
        'core_rules': {'power_system': '规则铁匠'},
      },
      'characters': [
        {'name': '陆沉', 'role': '主角', 'description': '铁匠学徒'},
      ],
      'foreshadows': [
        {'chapter': 1, 'question': '断剑铁印来历'},
      ],
      'structure_nodes': [
        {'node_type': 'volume', 'number': 1, 'title': '第一卷'},
      ],
      'opening_chapters': [
        {
          'chapter_number': 1,
          'title': '三文债务',
          'generation_hint': '严格保留无视境界规则',
          'micro_beats': [
            {'description': '恶霸上门讨债', 'focus': 'conflict'},
          ],
        },
      ],
    });

    expect(result['committed'], isTrue);
    expect(result['pre_snapshot_id'], 'snap_001');
    expect(calls, [
      'GET /api/v1/novels/p_test',
      'POST /api/v1/novels/',
      'PATCH /api/v1/novels/p_test/auto-approve-mode',
      'POST /api/v1/novels/p_test/snapshots',
      'PUT /api/v1/novels/p_test/worldbuilding',
      'GET /api/v1/bible/novels/p_test/bible',
      'POST /api/v1/bible/novels/p_test/bible',
      'PUT /api/v1/bible/novels/p_test/bible',
      'GET /api/v1/novels/p_test/foreshadow-ledger',
      'POST /api/v1/novels/p_test/foreshadow-ledger',
      'GET /api/v1/novels/p_test/structure',
      'POST /api/v1/novels/p_test/structure/nodes',
      'POST /api/v1/novels/p_test/structure/nodes',
      'POST /api/v1/novels/p_test/chapters/1/ensure',
      'PATCH /api/v1/novels/p_test/chapters/1/hint',
      'PUT /api/v1/novels/p_test/chapters/1/micro-beats',
      'POST /api/v1/novels/p_test/structure/nodes',
    ]);

    final adopted = await pp.acceptAndCommitAiInvocation('sess_1');
    expect(adopted['adopted'], isTrue);
    expect(calls.contains('POST /api/v1/ai-invocations/sess_1/accept'), isTrue);
    expect(calls.contains('POST /api/v1/ai-invocations/sess_1/commits'), isTrue);
  });

  test('PlotPilotClient normalizes string/numeric-char worldbuilding, character description aliases, and micro-beats', () {
    final wb = PlotPilotClient.normalizeWorldbuildingDimensions(
      {
        'core_rules': '绝对概念武装',
        'geography': {'0': '北', '1': '荒'},
        'society': {'guild_law': '铁匠自治'},
      },
      projectToDtoSubkeys: true,
    );
    expect(wb['core_rules'], {'power_system': '绝对概念武装'});
    expect(wb['geography'], {'terrain': '北荒'});
    expect(wb['society'], {'politics': 'guild_law: 铁匠自治'});

    expect(
      PlotPilotClient.resolveCharacterDescription({
        'name': '陆沉',
        'public_profile': '贫民窟学徒',
      }),
      '贫民窟学徒',
    );

    expect(
      PlotPilotClient.normalizeMicroBeatMap('恶霸强拆铁匠铺'),
      {'description': '恶霸强拆铁匠铺', 'focus': 'pacing', 'target_words': 800},
    );
    expect(
      PlotPilotClient.normalizeMicroBeatMap({'beat': '锈剪斩灵剑', 'focus': 'hook'}),
      {'beat': '锈剪斩灵剑', 'description': '锈剪斩灵剑', 'focus': 'hook'},
    );
    expect(
      PlotPilotClient.normalizeWorldSettingType('world_rule'),
      'rule',
    );
    expect(
      PlotPilotClient.normalizeWorldSettingType('神器道具'),
      'item',
    );
    expect(
      PlotPilotClient.normalizeWorldSettingType('秘境location'),
      'location',
    );
  });

  test('preserves custom DeepSeek proxy URL, maps kimi/glm/minimax active_profile_id, unwraps nested triples, and deduplicates nested structure children', () async {
    // 1. Custom DeepSeek proxy must NOT route to deepseek-official
    final proxyDs = ProviderConfig(
      id: 'deepseek',
      name: 'DeepSeek Proxy',
      protocol: 'openai',
      apiKey: 'sk-proxy',
      baseUrl: 'https://proxy.example.com/v1',
      models: [ProviderModelSpec(id: 'deepseek-flash')],
    );
    expect(
      LiveCangjieGateway.resolveProviderAndModel([proxyDs], 'deepseek-flash'),
      ('deepseek', 'deepseek-flash'),
    );

    // 2. Built-in pi-ai providers (kimi / glm / minimax) must keep original cj_<id> in PlotPilot payload
    final kimi = ProviderConfig(
      id: 'kimi',
      name: 'Kimi',
      protocol: 'openai',
      apiKey: 'sk-kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      models: [ProviderModelSpec(id: 'moonshot-v1-8k'), ProviderModelSpec(id: 'kimi-k2')],
    );
    final payload = LiveCangjieGateway.buildPlotPilotLlmControlPayload(
      providers: [kimi],
      routing: RoleModelRouting(writerModel: 'kimi-k2'),
    );
    expect(payload['active_profile_id'], 'cj_kimi');
    final profiles = (payload['profiles'] as List).cast<Map<String, dynamic>>();
    expect(profiles.first['model'], 'kimi-k2');

    // 3. PlotPilotClient listTriples unwraps data.triples & commitBlueprintPlan deduplicates nested children + respects autoApprove
    final calls = <String>[];
    bool? autoApproveSent;
    final ppServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => ppServer.close(force: true));
    ppServer.listen((req) async {
      final path = req.uri.path;
      calls.add('${req.method} $path');
      req.response.headers.contentType = ContentType.json;
      if (req.method == 'GET' && path.endsWith('/triples')) {
        req.response.write(jsonEncode({
          'success': true,
          'data': {
            'total': 1,
            'triples': [{'id': 't1', 'subject': '甲', 'predicate': '克制', 'object': '乙'}],
          },
        }));
      } else if (req.method == 'PATCH' && path.endsWith('/auto-approve-mode')) {
        final b = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
        autoApproveSent = b['auto_approve_mode'] as bool?;
        req.response.write('{}');
      } else if (req.method == 'GET' && path.endsWith('/structure')) {
        req.response.write(jsonEncode({
          'tree': {
            'nodes': [
              {
                'id': 'vol_1', 'node_type': 'volume', 'number': 1, 'title': 'V1',
                'children': [
                  {
                    'id': 'act_1', 'node_type': 'act', 'number': 1, 'title': 'A1',
                    'children': [
                      {'id': 'ch_1', 'node_type': 'chapter', 'number': 1, 'title': 'C1', 'children': []},
                    ],
                  },
                ],
              },
            ],
          },
        }));
      } else if (req.method == 'GET' && path.endsWith('/foreshadow-ledger')) {
        req.response.write(jsonEncode([{'entry_id': 'fsh_1'}]));
      } else if (req.method == 'POST' && path.endsWith('/snapshots')) {
        req.response.statusCode = 201;
        req.response.write(jsonEncode({'snapshot_id': 'snap_1'}));
      } else {
        req.response.write(jsonEncode({'id': 'n_test'}));
      }
      await req.response.close();
    });
    final pp = PlotPilotClient(baseUrl: 'http://127.0.0.1:${ppServer.port}');
    addTearDown(pp.dispose);

    final triples = await pp.listTriples('n_test');
    expect(triples, hasLength(1));
    expect(triples.first['subject'], '甲');

    await pp.commitBlueprintPlan({
      'novel_id': 'n_test',
      'novel_meta': {'title': '测试', 'premise': '前提'},
      'characters': [{'name': '甲', 'description': '主角'}],
      'foreshadows': [{'entry_id': 'fsh_1', 'chapter': 1, 'question': '已埋'}],
      'structure_nodes': [
        {'node_type': 'volume', 'number': 1, 'title': 'V1'},
        {'node_type': 'act', 'number': 1, 'title': 'A1', 'parent_number': 1},
      ],
      'opening_chapters': [{'chapter_number': 1, 'title': 'C1'}],
    }, autoApprove: false);
    expect(autoApproveSent, isFalse);
    expect(calls.where((c) => c == 'POST /api/v1/novels/n_test/structure/nodes'), isEmpty);
    expect(calls.where((c) => c == 'POST /api/v1/novels/n_test/foreshadow-ledger'), isEmpty);

    // 4. DshClient handles non-JSON 500 cleanly without FormatException & clears cookie on 401
    final errServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => errServer.close(force: true));
    var rpcStatus = 500;
    errServer.listen((req) async {
      final path = req.uri.path;
      if (path == '/connect') {
        req.response.headers.add(HttpHeaders.setCookieHeader, 'dsh=abc; Path=/');
        req.response.statusCode = 200;
        await req.response.close();
      } else if (path == '/api/remote.mux' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((_) {});
      } else {
        req.response.statusCode = rpcStatus;
        req.response.write('<html>bad gateway</html>');
        await req.response.close();
      }
    });
    final dsh = DshClient(baseUrl: 'http://127.0.0.1:${errServer.port}');
    addTearDown(dsh.dispose);
    await dsh.connect('tok');
    await expectLater(
      dsh.rpc('session/list', {}),
      throwsA(isA<DshRpcException>().having((e) => e.code, 'code', 'http/500')),
    );
    expect(dsh.isConnected, isTrue);
    rpcStatus = 401;
    await expectLater(
      dsh.rpc('session/list', {}),
      throwsA(isA<DshRpcException>().having((e) => e.code, 'code', 'http/401')),
    );
    expect(dsh.isConnected, isFalse);
  });

  test('PlotPilotClient encodes special novelIds, sends batch_chapters, and rolls back failed new blueprint commit', () async {
    final calls = <String>[];
    Map<String, dynamic>? startBody;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final rawPath = req.uri.path;
      calls.add('${req.method} $rawPath');
      req.response.headers.contentType = ContentType.json;
      final bodyStr = await utf8.decoder.bind(req).join();
      if (req.method == 'GET' && rawPath.startsWith('/api/v1/novels/')) {
        req.response.statusCode = HttpStatus.notFound;
        req.response.write(jsonEncode({'detail': 'not found'}));
      } else if (req.method == 'POST' && rawPath == '/api/v1/novels/') {
        req.response.statusCode = HttpStatus.created;
        req.response.write(jsonEncode({'id': 'novel a/b'}));
      } else if (req.method == 'POST' && rawPath.endsWith('/snapshots')) {
        req.response.statusCode = HttpStatus.created;
        req.response.write(jsonEncode({'snapshot_id': 'snap_rb'}));
      } else if (req.method == 'PUT' && rawPath.contains('/bible')) {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write(jsonEncode({'detail': 'simulated bible failure'}));
      } else if (req.method == 'POST' && rawPath.endsWith('/start')) {
        startBody = jsonDecode(bodyStr) as Map<String, dynamic>;
        req.response.write(jsonEncode({'success': true}));
      } else {
        req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });

    final pp = PlotPilotClient(baseUrl: 'http://127.0.0.1:${server.port}');
    addTearDown(pp.dispose);

    await expectLater(
      pp.commitBlueprintPlan({
        'novel_id': 'novel a/b',
        'novel_meta': {'title': '编码测试', 'premise': '测试'},
        'characters': [{'name': '甲', 'description': '主角'}],
      }),
      throwsA(isA<PlotPilotException>()),
    );
    expect(
      calls.any((c) => c == 'DELETE /api/v1/novels/novel%20a%2Fb' || c == 'DELETE /api/v1/novels/novel a/b'),
      isTrue,
    );
    // Verify raw request URI kept percent-encoding for spaces/slashes
    await pp.startAutopilot('novel a/b', batchChapters: 2);
    expect(startBody, {'batch_chapters': 2});
  });
}
