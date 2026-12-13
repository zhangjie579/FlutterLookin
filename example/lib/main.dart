import 'package:FlutterLookin/FlutterLookin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'native.dart' as demo;

void main() {
  final screenshotKey = kProfileMode ? GlobalKey() : null;
  demo.main(screenshotKey: screenshotKey);
  FlutterLookin.start(
    enabled: kDebugMode || kProfileMode,
    screenshotKey: screenshotKey,
  );
}
