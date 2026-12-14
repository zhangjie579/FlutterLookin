#!/bin/sh
# Pass a local FlutterBoost 5 checkout. Keep optional dependencies out of the plugin.
set -eu
boost=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
root=$(pwd)
temp=$(mktemp -d "${TMPDIR:-/tmp}/flutterlookin-boost.XXXXXX")
cd "$temp"
cat > pubspec.yaml <<YAML
name: boost_snapshot_test
environment:
  sdk: ^3.8.0
dependencies:
  flutter:
    sdk: flutter
  flutter_boost:
    path: "$boost"
  FlutterLookin:
    path: "$root"
dev_dependencies:
  flutter_test:
    sdk: flutter
YAML
cat > boost_test.dart <<'DART'
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_boost/src/boost_container.dart';
import 'package:flutter_boost/src/boost_navigator.dart';
import 'package:flutter_boost/src/container_overlay.dart';
import 'package:FlutterLookin/src/snapshot.dart';

void main() {
  testWidgets('only the active FlutterBoost container is captured', (tester) async {
    BoostNavigator.instance.routeFactory = (settings, id) => MaterialPageRoute(
      settings: settings, builder: (_) => Text(settings.name!));
    ContainerOverlayEntry page(String id) => ContainerOverlayEntry(
      BoostContainer(pageInfo: PageInfo(pageName: id, uniqueId: id, withContainer: true)));
    final a = page('Page A'), b = page('Page B');
    await tester.pumpWidget(MaterialApp(home: Overlay(initialEntries:[a,b])));
    await tester.pumpAndSettle();
    Future<List> texts() async => ((await capture(includeImage:false))['nodes'] as List)
        .map((n)=>n['text']).whereType<String>().toList();
    expect(find.text('Page A',skipOffstage:false), findsOneWidget);
    expect(await texts(), ['Page B']);
    b.remove();
    await tester.pumpAndSettle();
    expect(await texts(), ['Page A']);
  });
}
DART
flutter pub get --offline
flutter test --no-pub -r expanded boost_test.dart
