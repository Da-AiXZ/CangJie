import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class DshRpcException implements Exception {
  final String code;
  final String message;

  DshRpcException(this.code, this.message);

  @override
  String toString() => 'DshRpcException($code): $message';
}

/// HTTP + WebSocket Mux client speaking the dsh gateway protocol (:3080).
class DshClient {
  final String baseUrl;
  final HttpClient _http;

  String? _cookie;
  WebSocket? _ws;
  String? _eventsClientId;
  int _rpcCounter = 0;
  int _streamCounter = 0;
  final Map<String, void Function(Map<String, dynamic>)> _streamHandlers = {};
  final StreamController<Map<String, dynamic>> _eventBus =
      StreamController<Map<String, dynamic>>.broadcast();
  static final Random _random = Random.secure();

  /// Generates an RFC 4122 v4 requestId for idempotent `session/prompt` delivery.
  static String generateRequestId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  DshClient({this.baseUrl = 'http://127.0.0.1:3080'})
      : _http = HttpClient()
          ..connectionTimeout = const Duration(seconds: 5);

  bool get isConnected => _cookie != null;
  Stream<Map<String, dynamic>> get muxMessages => _eventBus.stream;

  void dispose() {
    _ws?.close();
    _ws = null;
    _http.close(force: true);
    _eventBus.close();
  }

  /// Authenticate via `/connect?token=...&interactions=answer` and open `/api/remote.mux`.
  Future<void> connect(String token) async {
    final uri = Uri.parse(
      '$baseUrl/connect?token=${Uri.encodeQueryComponent(token)}&interactions=answer',
    );
    final req = await _http.getUrl(uri);
    req.followRedirects = false;
    final res = await req.close();
    await res.drain<void>();
    final setCookies = res.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    if (setCookies.isEmpty) {
      throw DshRpcException('auth/no-cookie', 'dsh /connect returned no session cookie');
    }
    _cookie = setCookies.map((c) => c.split(';').first).join('; ');
    await _ensureWebSocket();
  }

  Future<void> _ensureWebSocket() async {
    if (_ws != null && _ws!.readyState == WebSocket.open) return;
    final cookie = _cookie;
    if (cookie == null) {
      throw DshRpcException('auth/not-connected', 'Call connect(token) first');
    }
    final wsUrl = baseUrl.replaceFirst('http://', 'ws://').replaceFirst('https://', 'wss://');
    _ws = await WebSocket.connect(
      '$wsUrl/api/remote.mux',
      headers: {
        HttpHeaders.cookieHeader: cookie,
        'Origin': baseUrl,
      },
    );
    _ws!.listen(
      _onWsData,
      onDone: () => _handleSocketDrop('WebSocket connection closed'),
      onError: (e) => _handleSocketDrop('WebSocket error: $e'),
    );

    // Open owner forwarded-events waterfall (`$events`) so ask_user_question works.
    final evStreamId = 'ev_${++_streamCounter}';
    _streamHandlers[evStreamId] = (msg) {
      if (msg['type'] != 'item') return;
      final val = msg['value'];
      if (val is! Map) return;
      final ev = val.cast<String, dynamic>();
      if (ev['type'] == 'ready' && ev['clientId'] is String) {
        _eventsClientId = ev['clientId'] as String;
      }
      _eventBus.add({'_stream': r'$events', ...ev});
    };
    _ws!.add(jsonEncode({
      'type': 'open',
      'streamId': evStreamId,
      'endpoint': r'$events',
      'payload': {'args': <String, dynamic>{}},
    }));
  }

  void _handleSocketDrop(String reason) {
    _ws = null;
    _eventsClientId = null;
    final staleFollows = _streamHandlers.entries
        .where((e) => e.key.startsWith('follow_'))
        .toList();
    for (final entry in staleFollows) {
      _streamHandlers.remove(entry.key);
      entry.value({'type': 'error', 'error': reason});
    }
  }

  void _onWsData(dynamic raw) {
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = decoded.cast<String, dynamic>();
      final streamId = map['streamId'] as String?;
      if (streamId != null && _streamHandlers.containsKey(streamId)) {
        _streamHandlers[streamId]!(map);
      }
    } catch (_) {
      // ignore malformed frames
    }
  }

  Future<dynamic> rpc(String method, Map<String, dynamic> args) async {
    final cookie = _cookie;
    if (cookie == null) {
      throw DshRpcException('auth/not-connected', 'dsh session is not authenticated');
    }
    final uri = Uri.parse('$baseUrl/api/$method');
    final req = await _http.postUrl(uri);
    req.headers.contentType = ContentType.json;
    req.headers.set(HttpHeaders.cookieHeader, cookie);
    req.headers.set('Origin', baseUrl);
    final payloadBytes = utf8.encode(jsonEncode({
      'type': 'client-request',
      'rpcId': 'cj_${++_rpcCounter}',
      'method': method,
      'payload': {'args': args},
    }));
    req.contentLength = payloadBytes.length;
    req.add(payloadBytes);
    final res = await req.close();
    final raw = await res.transform(utf8.decoder).join();
    if (res.statusCode >= 400 && raw.isEmpty) {
      throw DshRpcException('http/${res.statusCode}', 'dsh RPC failed: HTTP ${res.statusCode}');
    }
    final parsed = jsonDecode(raw) as Map<String, dynamic>;
    final result = parsed['result'] as Map<String, dynamic>?;
    if (result == null) {
      throw DshRpcException('protocol/invalid', raw);
    }
    if (result['ok'] == true) {
      return result['value'];
    }
    final err = (result['error'] as Map?)?.cast<String, dynamic>() ?? const {};
    throw DshRpcException(
      (err['code'] as String?) ?? 'rpc/error',
      (err['message'] as String?) ?? raw,
    );
  }

  Future<List<Map<String, dynamic>>> listSessions() async {
    final val = await rpc('session/list', {'_request': <String, dynamic>{}});
    if (val is Map && val['items'] is List) {
      return (val['items'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    return const [];
  }

  Future<String> createSession({
    required String cwd,
    String agentPreset = 'cangjie',
  }) async {
    final val = await rpc('session/create', {
      'request': {
        'cwd': cwd,
        'agentPreset': agentPreset,
      },
    }) as Map;
    return val['sessionId'] as String;
  }

  Future<void> selectModel({
    required String sessionId,
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async {
    await rpc('session/selectModel', {
      'request': {
        'sessionId': sessionId,
        'provider': provider,
        'model': model,
        'reasoningEffort': ?reasoningEffort,
      },
    });
  }

  Future<void> sendPrompt({
    required String sessionId,
    required String requestId,
    required String text,
    String mode = 'queue',
  }) async {
    await rpc('session/prompt', {
      'request': {
        'requestId': requestId,
        'sessionId': sessionId,
        'mode': mode,
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    });
  }

  Future<void> cancelSession(String sessionId) async {
    await rpc('session/cancel', {
      'request': {'sessionId': sessionId},
    });
  }

  /// Answer a pending `user-questions/request` or `approval/request` waterfall card.
  Future<void> answerRemoteEvent({
    required String eventId,
    required Object? answerValue,
  }) async {
    final clientId = _eventsClientId;
    if (clientId == null) {
      throw DshRpcException('events/not-ready', 'Remote event client not initialized');
    }
    await rpc(r'$events/result', {
      'clientId': clientId,
      'eventId': eventId,
      'outcome': {
        'kind': 'result',
        'value': answerValue,
      },
    });
  }

  /// Reject/dismiss a pending remote waterfall event cleanly.
  Future<void> rejectRemoteEvent({
    required String eventId,
    String code = 'ASK_CANCELLED',
    String message = 'User dismissed interaction',
  }) async {
    final clientId = _eventsClientId;
    if (clientId == null) return;
    await rpc(r'$events/result', {
      'clientId': clientId,
      'eventId': eventId,
      'outcome': {
        'kind': 'rejected',
        'error': {
          'name': 'UserQuestionError',
          'message': message,
          'code': code,
        },
      },
    });
  }

  /// Subscribe to live events + assistant streaming chunks for one Session.
  Stream<Map<String, dynamic>> followSession(
    String sessionId, {
    void Function()? onSnapshot,
  }) async* {
    await _ensureWebSocket();
    final streamId = 'follow_${++_streamCounter}';
    final controller = StreamController<Map<String, dynamic>>();
    var snapshotDelivered = false;
    _streamHandlers[streamId] = (msg) {
      final t = msg['type'];
      if (t == 'item' && msg['value'] is Map) {
        final value = (msg['value'] as Map).cast<String, dynamic>();
        if (!snapshotDelivered && value['type'] == 'snapshot') {
          snapshotDelivered = true;
          onSnapshot?.call();
        }
        controller.add(value);
      } else if (t == 'error') {
        if (!snapshotDelivered) {
          snapshotDelivered = true;
          onSnapshot?.call();
        }
        controller.add({'type': 'stream_error', 'error': msg['error']});
        controller.close();
      } else if (t == 'end') {
        if (!snapshotDelivered) {
          snapshotDelivered = true;
          onSnapshot?.call();
        }
        controller.close();
      }
    };
    _ws!.add(jsonEncode({
      'type': 'open',
      'streamId': streamId,
      'endpoint': 'session/follow',
      'payload': {
        'args': {
          'request': {
            'address': {'kind': 'session', 'sessionId': sessionId},
            'activate': true,
            'assistantStream': true,
          },
        },
      },
    }));
    controller.onCancel = () {
      _streamHandlers.remove(streamId);
      if (_ws != null && _ws!.readyState == WebSocket.open) {
        _ws!.add(jsonEncode({'type': 'cancel', 'streamId': streamId}));
      }
    };
    yield* controller.stream;
  }

  Future<void> setCredential(String ref, String value) async {
    await rpc('credentials/set', {'ref': ref, 'value': value});
  }

  Future<void> mutateSettings({
    required String ns,
    required List<Map<String, dynamic>> ops,
    int? expectedRevision,
  }) async {
    await rpc('settings/mutate', {
      'ns': ns,
      'ops': ops,
      'expectedRevision': ?expectedRevision,
    });
  }

  Future<List<Map<String, dynamic>>> describeSettings() async {
    final val = await rpc('settings/describe', <String, dynamic>{});
    if (val is List) {
      return val.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return const [];
  }

  Future<List<Map<String, dynamic>>> listConfigurableProviders() async {
    final val = await rpc('llm/listConfigurableProviders', <String, dynamic>{});
    if (val is List) {
      return val.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return const [];
  }
}
