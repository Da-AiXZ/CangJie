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
  final Duration rpcTimeout;

  String? _cookie;
  WebSocket? _ws;
  String? _eventsClientId;
  Future<void>? _wsConnectTask;
  bool _disposed = false;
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

  DshClient({
    this.baseUrl = 'http://127.0.0.1:3080',
    this.rpcTimeout = const Duration(seconds: 20),
  }) : _http = HttpClient()..connectionTimeout = const Duration(seconds: 5);

  bool get isConnected =>
      _cookie != null && _ws != null && _ws!.readyState == WebSocket.open;
  Stream<Map<String, dynamic>> get muxMessages => _eventBus.stream;

  /// Clears auth cookie, active WebSocket, and mux handlers so a restarted DSH
  /// instance with a newly issued token can be connected cleanly.
  void resetConnection() {
    final ws = _ws;
    _ws = null;
    _wsConnectTask = null;
    _cookie = null;
    _eventsClientId = null;
    _streamHandlers.clear();
    ws?.close();
  }

  void dispose() {
    _disposed = true;
    final ws = _ws;
    _ws = null;
    _cookie = null;
    _eventsClientId = null;
    _streamHandlers.clear();
    ws?.close();
    _http.close(force: true);
    if (!_eventBus.isClosed) {
      _eventBus.close();
    }
  }

  /// Authenticate via `/connect?token=...&interactions=answer` and open `/api/remote.mux`.
  Future<void> connect(String token) async {
    final uri = Uri.parse(
      '$baseUrl/connect?token=${Uri.encodeQueryComponent(token)}&interactions=answer',
    );
    final req = await _http.getUrl(uri).timeout(rpcTimeout);
    req.followRedirects = false;
    final res = await req.close().timeout(rpcTimeout);
    await res.drain<void>().timeout(rpcTimeout);
    if (res.statusCode >= 400) {
      throw DshRpcException(
        'http/${res.statusCode}',
        'dsh /connect rejected: HTTP ${res.statusCode}',
      );
    }
    final setCookies = res.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
    if (setCookies.isEmpty) {
      throw DshRpcException('auth/no-cookie', 'dsh /connect returned no session cookie');
    }
    final cookie = setCookies.map((c) => c.split(';').first).join('; ');
    await _ensureWebSocket(cookieOverride: cookie);
    _cookie = cookie;
  }

  Future<void> ensureSocket() => _ensureWebSocket();

  Future<void> _ensureWebSocket({String? cookieOverride}) async {
    if (_ws != null && _ws!.readyState == WebSocket.open) return;
    final inflight = _wsConnectTask;
    if (inflight != null) {
      await inflight;
      return;
    }
    final cookie = cookieOverride ?? _cookie;
    if (cookie == null) {
      throw DshRpcException('auth/not-connected', 'Call connect(token) first');
    }
    final task = () async {
      final wsUrl = baseUrl
          .replaceFirst('http://', 'ws://')
          .replaceFirst('https://', 'wss://');
      final ws = await WebSocket.connect(
        '$wsUrl/api/remote.mux',
        headers: {
          HttpHeaders.cookieHeader: cookie,
          'Origin': baseUrl,
        },
      ).timeout(const Duration(seconds: 8));
      if (_disposed) {
        await ws.close();
        throw DshRpcException('client/disposed', 'DshClient disposed during connect');
      }
      _ws = ws;
      ws.listen(
        _onWsData,
        onDone: () => _handleSocketDrop(ws, 'WebSocket connection closed'),
        onError: (e) => _handleSocketDrop(ws, 'WebSocket error: $e'),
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
        if (!_eventBus.isClosed) {
          _eventBus.add({'_stream': r'$events', ...ev});
        }
      };
      ws.add(jsonEncode({
        'type': 'open',
        'streamId': evStreamId,
        'endpoint': r'$events',
        'payload': {'args': <String, dynamic>{}},
      }));
    }();
    _wsConnectTask = task;
    try {
      await task;
    } finally {
      if (identical(_wsConnectTask, task)) {
        _wsConnectTask = null;
      }
    }
  }

  void _handleSocketDrop(WebSocket source, String reason) {
    if (!identical(_ws, source)) return;
    _ws = null;
    _eventsClientId = null;
    final staleIds = _streamHandlers.keys
        .where((k) => k.startsWith('follow_') || k.startsWith('ev_'))
        .toList();
    for (final id in staleIds) {
      final handler = _streamHandlers.remove(id);
      if (id.startsWith('follow_') && handler != null) {
        handler({'type': 'error', 'error': reason});
      }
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
    final req = await _http.postUrl(uri).timeout(rpcTimeout);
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
    final res = await req.close().timeout(rpcTimeout);
    final raw = await res.transform(utf8.decoder).join().timeout(rpcTimeout);
    if (res.statusCode == 401 || res.statusCode == 403) {
      _cookie = null;
      throw DshRpcException(
        'http/${res.statusCode}',
        'dsh authentication expired: HTTP ${res.statusCode}',
      );
    }
    if (res.statusCode >= 400 && raw.isEmpty) {
      throw DshRpcException('http/${res.statusCode}', 'dsh RPC failed: HTTP ${res.statusCode}');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw DshRpcException(
        'http/${res.statusCode}',
        raw.isNotEmpty ? raw : 'dsh RPC returned non-JSON HTTP ${res.statusCode}',
      );
    }
    if (decoded is! Map) {
      throw DshRpcException('protocol/invalid', raw);
    }
    final parsed = decoded.cast<String, dynamic>();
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
    final ws = _ws;
    if (ws == null || ws.readyState != WebSocket.open) {
      throw DshRpcException('ws/closed', 'WebSocket not open after connect');
    }
    final streamId = 'follow_${++_streamCounter}';
    final controller = StreamController<Map<String, dynamic>>();
    var snapshotDelivered = false;
    void finishStream() {
      _streamHandlers.remove(streamId);
      if (!snapshotDelivered) {
        snapshotDelivered = true;
        onSnapshot?.call();
      }
      if (!controller.isClosed) {
        controller.close();
      }
    }

    _streamHandlers[streamId] = (msg) {
      final t = msg['type'];
      if (t == 'item' && msg['value'] is Map) {
        final value = (msg['value'] as Map).cast<String, dynamic>();
        if (!snapshotDelivered && value['type'] == 'snapshot') {
          snapshotDelivered = true;
          onSnapshot?.call();
        }
        if (!controller.isClosed) {
          controller.add(value);
        }
      } else if (t == 'error') {
        if (!controller.isClosed) {
          controller.add({'type': 'stream_error', 'error': msg['error']});
        }
        finishStream();
      } else if (t == 'end') {
        finishStream();
      }
    };
    try {
      ws.add(jsonEncode({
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
    } catch (e) {
      _streamHandlers.remove(streamId);
      await controller.close();
      rethrow;
    }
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
