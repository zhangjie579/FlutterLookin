import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'panel.dart';

Future<HttpServer> serve(
  int port,
  Future<Map<String, Object?>> Function(String?) snapshot, {
  void Function(Uri)? onListening,
}) async {
  late final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on SocketException catch (error) {
    // EADDRINUSE is 98 on Android/Linux and 48 on iOS/Darwin. Dart reports
    // a same-process listener as -1 with a shared-flag message instead.
    final code = error.osError?.errorCode;
    final sameProcess =
        code == -1 &&
        (error.osError?.message.contains('shared flag to bind()') ?? false);
    if (port == 0 || (!{48, 98}.contains(code) && !sameProcess)) rethrow;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  }
  final random = Random.secure();
  final path =
      '/${base64Url.encode(List.generate(24, (_) => random.nextInt(256)))}/';
  final address = Uri.http('127.0.0.1:${server.port}', path);
  debugPrint('FlutterLookin • $address');
  var busy = false;
  server.listen((request) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Frame-Options', 'DENY')
      ..set('X-Content-Type-Options', 'nosniff');
    try {
      if (request.method != 'GET' || request.headers.host != '127.0.0.1') {
        response.statusCode = 403;
      } else if (request.uri.path == path) {
        response.headers.contentType = ContentType.html;
        response.write(panel);
      } else if (request.uri.path == '${path}info') {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'service': 'FlutterLookin',
            'platform': Platform.operatingSystem,
            'pid': pid,
          }),
        );
      } else if (request.uri.path == '${path}snapshot') {
        if (busy) {
          response.statusCode = 429;
          response.write('正在采集，请稍后刷新');
        } else {
          busy = true;
          try {
            final data = await snapshot(request.uri.queryParameters['engine']);
            response.headers.contentType = ContentType.json;
            response.write(jsonEncode(data));
          } catch (error) {
            response.statusCode = 503;
            response.write('采集失败，请将 Flutter 页面切回前台后刷新。$error');
          } finally {
            busy = false;
          }
        }
      } else {
        response.statusCode = 404;
      }
      await response.close();
    } on IOException {
      // Browser closed while the frame was being encoded.
    }
  });
  onListening?.call(address);
  return server;
}
