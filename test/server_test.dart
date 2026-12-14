import 'dart:convert';
import 'dart:io';
import 'package:FlutterLookin/src/server.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses a free port when the requested port is occupied', () async {
    final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(occupied.close);
    final originalPrint = debugPrint;
    String? message;
    late final HttpServer server;
    Uri? address;
    try {
      debugPrint = (s, {wrapWidth}) => message = s;
      server = await serve(
        occupied.port,
        (_) async => {'width': 320},
        onListening: (uri) => address = uri,
      );
    } finally {
      debugPrint = originalPrint;
    }
    addTearDown(() => server.close(force: true));
    expect(server.port, isNot(occupied.port));
    expect(address.toString(), message!.split(' ').last);
    expect(Uri.parse(message!.split(' ').last).port, server.port);

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse(message!.split(' ').last));
    final response = await request.close();
    expect(response.statusCode, 200);
  });

  test(
    'loopback serves only the session page and read-only snapshot',
    () async {
      final log = debugPrint;
      String? message;
      debugPrint = (s, {wrapWidth}) => message = s;
      final server = await serve(0, (_) async => {'width': 320});
      debugPrint = log;
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });
      final url = Uri.parse(message!.split(' ').last);
      Future<String> request(
        String path,
        int status, {
        String method = 'GET',
      }) async {
        final req = await client.openUrl(method, url.resolve(path));
        final response = await req.close();
        expect(response.statusCode, status);
        return utf8.decoder.bind(response).join();
      }

      expect(await request('', 200), contains('FlutterLookin'));
      final info = jsonDecode(await request('info', 200));
      expect(info['service'], 'FlutterLookin');
      expect(info['platform'], Platform.operatingSystem);
      expect(info['pid'], pid);
      await request('/info', 404);
      expect(await request('snapshot', 200), '{"width":320}');
      await request('/snapshot', 404);
      await request('snapshot', 403, method: 'POST');
    },
  );
}
