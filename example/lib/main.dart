import 'package:FlutterLookin/FlutterLookin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'sample.dart';

void main() {
  final screenshotKey = kProfileMode || kReleaseMode ? GlobalKey() : null;
  runApp(
    screenshotKey == null
        ? const MaterialApp(home: Sample())
        : RepaintBoundary(
            key: screenshotKey,
            child: const MaterialApp(home: Sample()),
          ),
  );
  FlutterLookin.start(enabled: true, screenshotKey: screenshotKey);
}
