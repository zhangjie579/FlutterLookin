import 'dart:async';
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
  static const _channel = MethodChannel('dev.flutterlookin/coordinator');

  /// Called by Flutter's generated Dart plugin registrant in each engine.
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
    // Flutter invokes the registrant before main. Wait for the host to
    // initialize its binding without forcing a particular binding or Zone.
    // The Android coordinator is packaged only in Debug builds. Flutter's
    // debugBindingType() is also always null when assertions are disabled.
    if (Platform.isAndroid && kDebugMode) Timer.run(_attach);
    developer.registerExtension('ext.flutterlookin.snapshot', (
      method,
      params,
    ) async {
      try {
        return developer.ServiceExtensionResponse.result(
          jsonEncode(await _dartOnly(null)),
        );
      } catch (e) {
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.extensionError,
          e.toString(),
        );
      }
    });

    developer.registerExtension('ext.flutterlookin.layout', (method, params) async {
      try {
        return developer.ServiceExtensionResponse.result(
          jsonEncode(await _layout()),
        );
      } catch (e) {
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.extensionError,
          e.toString(),
        );
      }
    });
  }

  static void _attach() {
    if (BindingBase.debugBindingType() == null) {
      Timer(const Duration(milliseconds: 250), _attach);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'layout') throw MissingPluginException();
      return jsonEncode(await _layout());
    });
  }

  static Future<Map<String, Object?>> _layout() async {
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 4),
    );
    return capture(
      includeImage: false,
      includeLayers: true,
      rootName: flutterRootNodeWidgetName,
    );
  }

  static Future<Map<String, Object?>> _snapshot(String? engine) async {
    try {
      final data = await _channel.invokeMethod<String>('snapshot', engine);
      return jsonDecode(data!) as Map<String, Object?>;
    } on MissingPluginException {
      return _dartOnly(engine);
    }
  }

  static Future<Map<String, Object?>> _dartOnly(String? engine) async {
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
  /// Debug and Profile retain VM Service discovery.
  /// Pass enabled: true only in trusted builds that may expose UI data.
  static Future<void> start({
    int port = 47175,
    bool dartOnly = false,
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
      !kDebugMode || Platform.isIOS || dartOnly ? _dartOnly : _snapshot,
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
          debugPrint('FlutterLookin Bonjour 未启动，仍可手动连接：$error');
        }
      }
      debugPrint(
        Platform.isIOS
            ? 'FlutterLookin • iOS USB: iproxy ${server.port}:${server.port}'
            : 'FlutterLookin • adb forward tcp:${server.port} tcp:${server.port}',
      );
    } catch (error) {
      if (identical(_server, pending)) _server = null;
      debugPrint('FlutterLookin 端口不可用，其他引擎已启动时可共用已有入口。$error');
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
