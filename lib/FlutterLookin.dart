import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'src/server.dart';
import 'src/snapshot.dart';

/// Read-only inspector for Android and iOS Flutter views.
abstract final class FlutterLookin {
  /// Limit captures to the last onstage child of the frontmost matching
  /// widget. Set to null for the whole onstage hierarchy.
  static String? flutterRootNodeWidgetName;
  static Future<HttpServer>? _server;
  static Uri? _sessionUri;

  /// Full loopback address after awaiting [start], for internal debug menus.
  /// Anyone with access to this address can read the current UI.
  static Uri? get sessionUri => _sessionUri;

  static bool _registered = false;
  static GlobalKey? _screenshotKey;
  static const _discovery = MethodChannel('dev.flutterlookin/discovery');

  /// Called by Flutter's generated Dart plugin registrant on Android.
  /// Call explicitly on iOS Debug and Profile when not using [start].
  /// Pass [enabled] explicitly to opt in outside Debug builds.
  /// Release has no VM Service. Use [start] instead.
  static void registerWith({
    bool enabled = kDebugMode,
    GlobalKey? screenshotKey,
  }) {
    if (kReleaseMode ||
        !enabled ||
        !(Platform.isAndroid || Platform.isIOS) ||
        ui.RootIsolateToken.instance == null)
      return;
    if (screenshotKey != null) _screenshotKey = screenshotKey;
    if (_registered) return;
    _registered = true;
    developer.registerExtension('ext.flutterlookin.snapshot', (
      method,
      params,
    ) async {
      try {
        return developer.ServiceExtensionResponse.result(
          jsonEncode(await _snapshot()),
        );
      } catch (e) {
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.extensionError,
          e.toString(),
        );
      }
    });
  }

  static Future<Map<String, Object?>> _snapshot() async {
    await waitForSnapshotFrame();
    return capture(
      includeLayers: true,
      rootName: flutterRootNodeWidgetName,
      screenshotBoundary: _screenshotKey?.currentContext?.findRenderObject(),
    );
  }

  /// Starts the loopback HTTP endpoint. Profile and opted-in Release
  /// builds require the [screenshotKey] of a full-screen [RepaintBoundary].
  /// iOS Release also publishes Bonjour for automatic HTTP discovery.
  /// iOS Debug and Profile can also use VM Service discovery.
  /// Pass enabled: true only in trusted builds that may expose UI data.
  static Future<void> start({
    int port = 47175,
    bool enabled = kDebugMode,
    GlobalKey? screenshotKey,
  }) async {
    if (!enabled || !(Platform.isAndroid || Platform.isIOS) || _server != null)
      return;
    if (kReleaseMode) {
      if (screenshotKey == null) {
        throw ArgumentError.notNull('screenshotKey');
      }
      _screenshotKey = screenshotKey;
    } else {
      registerWith(enabled: enabled, screenshotKey: screenshotKey);
    }
    Uri? address;
    final pending = _server = serve(
      port,
      (_) => _snapshot(),
      onListening: (uri) => address = uri,
    );
    try {
      final server = await pending;
      if (!identical(_server, pending)) return;
      _sessionUri = address;
      if (Platform.isIOS && kReleaseMode && address != null) {
        try {
          await _discovery.invokeMethod<void>('publish', {
            'port': address!.port,
            'path': address!.path,
          });
        } catch (error) {
          debugPrint('FlutterLookin 本地网络未启动，仍可手动连接：$error');
        }
      }
      debugPrint(
        Platform.isIOS
            ? 'FlutterLookin • iOS USB: iproxy ${server.port}:${server.port}'
            : 'FlutterLookin • adb forward tcp:${server.port} tcp:${server.port}',
      );
    } catch (error) {
      if (identical(_server, pending)) _server = null;
      debugPrint('FlutterLookin HTTP 服务启动失败：$error');
    }
  }

  static Future<void> stop() async {
    final pending = _server;
    if (pending == null) return;
    try {
      if (Platform.isIOS && kReleaseMode) {
        try {
          await _discovery.invokeMethod<void>('stop');
        } catch (_) {}
      }
      await (await pending).close(force: true);
    } finally {
      _server = null;
      _sessionUri = null;
    }
  }
}
