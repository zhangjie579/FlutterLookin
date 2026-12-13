import 'package:flutter/material.dart';
import 'sample.dart';

void main({GlobalKey? screenshotKey}) {
  final route = WidgetsFlutterBinding.ensureInitialized()
      .platformDispatcher
      .defaultRouteName;
  final app = MaterialApp(
    initialRoute: '/',
    home: route == '/A' || route == '/B'
        ? Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Engine $route'),
                  const SizedBox(
                    height: 56,
                    width: 220,
                    child: AndroidView(viewType: 'demo/native'),
                  ),
                ],
              ),
            ),
          )
        : const Sample(),
  );
  runApp(
    screenshotKey == null
        ? app
        : RepaintBoundary(key: screenshotKey, child: app),
  );
}
