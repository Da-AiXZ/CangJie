import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

/// Live snapshot reported by Android's ProotRuntimeService.
class RuntimeStatus {
  final String phase; // idle | extracting | starting | ready | error | unavailable
  final bool ready;
  final bool plotpilotReady;
  final bool dshReady;
  final String plotpilotUrl;
  final String dshUrl;
  final String? dshToken;
  final String launchMode; // tawcroot | proot
  final double progress;
  final String message;
  final String? lastError;

  const RuntimeStatus({
    required this.phase,
    required this.ready,
    required this.plotpilotReady,
    required this.dshReady,
    required this.plotpilotUrl,
    required this.dshUrl,
    this.dshToken,
    this.launchMode = 'tawcroot',
    required this.progress,
    required this.message,
    this.lastError,
  });

  factory RuntimeStatus.fromMap(Map<Object?, Object?> raw) {
    return RuntimeStatus(
      phase: (raw['phase'] as String?) ?? 'idle',
      ready: (raw['ready'] as bool?) ?? false,
      plotpilotReady: (raw['plotpilotReady'] as bool?) ?? false,
      dshReady: (raw['dshReady'] as bool?) ?? false,
      plotpilotUrl: (raw['plotpilotUrl'] as String?) ?? 'http://127.0.0.1:8005',
      dshUrl: (raw['dshUrl'] as String?) ?? 'http://127.0.0.1:3080',
      dshToken: raw['dshToken'] as String?,
      launchMode: (raw['launchMode'] as String?) ?? 'tawcroot',
      progress: ((raw['progress'] as num?) ?? 0.0).toDouble(),
      message: (raw['message'] as String?) ?? '',
      lastError: raw['lastError'] as String?,
    );
  }

  factory RuntimeStatus.unavailable() => const RuntimeStatus(
        phase: 'unavailable',
        ready: false,
        plotpilotReady: false,
        dshReady: false,
        plotpilotUrl: 'http://127.0.0.1:8005',
        dshUrl: 'http://127.0.0.1:3080',
        launchMode: 'tawcroot',
        progress: 0.0,
        message: '未连接本地双核运行时',
      );
}

/// Bridge to Kotlin ProotRuntimeService & Android SpeechRecognizer.
class RuntimeBridge {
  static const MethodChannel _channel = MethodChannel('com.cangjie.novel/runtime');
  static const Duration _channelTimeout = Duration(seconds: 6);

  bool get isSupportedPlatform {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  Future<RuntimeStatus> ensureStarted() async {
    if (!isSupportedPlatform) return RuntimeStatus.unavailable();
    try {
      final raw = await _channel
          .invokeMapMethod<Object?, Object?>('ensureStarted')
          .timeout(_channelTimeout);
      if (raw == null) return RuntimeStatus.unavailable();
      return RuntimeStatus.fromMap(raw);
    } on MissingPluginException {
      return RuntimeStatus.unavailable();
    } on PlatformException catch (e) {
      return RuntimeStatus(
        phase: 'error',
        ready: false,
        plotpilotReady: false,
        dshReady: false,
        plotpilotUrl: 'http://127.0.0.1:8005',
        dshUrl: 'http://127.0.0.1:3080',
        launchMode: 'tawcroot',
        progress: 0.0,
        message: e.message ?? '无法启动本地运行时服务',
        lastError: e.message ?? e.code,
      );
    } on TimeoutException {
      return RuntimeStatus.unavailable();
    }
  }

  Future<RuntimeStatus> getStatus() async {
    if (!isSupportedPlatform) return RuntimeStatus.unavailable();
    try {
      final raw = await _channel
          .invokeMapMethod<Object?, Object?>('getStatus')
          .timeout(_channelTimeout);
      if (raw == null) return RuntimeStatus.unavailable();
      return RuntimeStatus.fromMap(raw);
    } on MissingPluginException {
      return RuntimeStatus.unavailable();
    } on PlatformException {
      return RuntimeStatus.unavailable();
    } on TimeoutException {
      return RuntimeStatus.unavailable();
    }
  }

  Future<List<String>> getLogs() async {
    if (!isSupportedPlatform) return const [];
    try {
      final list = await _channel
          .invokeListMethod<String>('getLogs')
          .timeout(_channelTimeout);
      return list ?? const [];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    } on TimeoutException {
      return const [];
    }
  }

  Future<void> restartRuntime() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('restartRuntime').timeout(_channelTimeout);
    } on MissingPluginException {
      // ignore in headless tests
    } on TimeoutException {
      // ignore timeout on restart dispatch
    }
  }

  Future<void> stopRuntime() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('stopRuntime').timeout(_channelTimeout);
    } on MissingPluginException {
      // ignore in headless tests
    } on TimeoutException {
      // ignore timeout on stop dispatch
    }
  }

  Future<bool?> isIgnoringBatteryOptimizations() async {
    if (!isSupportedPlatform) return null;
    try {
      return await _channel
          .invokeMethod<bool>('isIgnoringBatteryOptimizations')
          .timeout(_channelTimeout);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!isSupportedPlatform) return false;
    try {
      return (await _channel
              .invokeMethod<bool>('requestIgnoreBatteryOptimizations')
              .timeout(_channelTimeout)) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<void> ensureWorkspace(String novelId) async {
    if (!isSupportedPlatform) return;
    try {
      await _channel
          .invokeMethod<bool>(
            'ensureWorkspace',
            <String, Object?>{'novelId': novelId},
          )
          .timeout(_channelTimeout);
    } on MissingPluginException {
      // ignore in headless tests
    } on PlatformException {
      // best effort workspace creation
    } on TimeoutException {
      // best effort workspace creation
    }
  }

  Future<String?> encryptSecret(String plain) async {
    if (!isSupportedPlatform || plain.isEmpty) return null;
    try {
      return await _channel
          .invokeMethod<String>('encryptSecret', <String, Object?>{'value': plain})
          .timeout(_channelTimeout);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<String?> decryptSecret(String payload) async {
    if (!isSupportedPlatform || payload.isEmpty) return null;
    try {
      return await _channel
          .invokeMethod<String>('decryptSecret', <String, Object?>{'value': payload})
          .timeout(_channelTimeout);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<String?> startSpeechRecognition() async {
    if (!isSupportedPlatform) return null;
    try {
      final text = await _channel
          .invokeMethod<String>('startSpeechRecognition')
          .timeout(const Duration(seconds: 60));
      return text?.trim();
    } on MissingPluginException {
      return null;
    }
  }
}
