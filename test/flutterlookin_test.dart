import 'dart:convert';
import 'dart:ui' as ui;
import 'package:FlutterLookin/src/snapshot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('keeps the real bounds of zero-area spacers', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 40,
              top: 60,
              child: SizedBox(key: ValueKey('horizontalSpacer'), width: 20),
            ),
            Positioned(
              left: 100,
              top: 60,
              child: SizedBox(key: ValueKey('verticalSpacer'), height: 20),
            ),
          ],
        ),
      ),
    );
    final snapshot = await capture(includeImage: false);
    expect(
      snapshot['buildMode'],
      kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug'),
    );
    final nodes = snapshot['nodes'] as List;
    expect(
      nodes.singleWhere(
        (node) => node['key'].toString().contains('horizontalSpacer'),
      )['rect'],
      [40, 60, 20, 0],
    );
    expect(
      nodes.singleWhere(
        (node) => node['key'].toString().contains('verticalSpacer'),
      )['rect'],
      [100, 60, 0, 20],
    );
  });

  testWidgets('captures the supplied repaint boundary and its layout', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              key: key,
              child: const ColoredBox(
                color: Color(0xFFFF0000),
                child: Text('Profile capture'),
              ),
            ),
            const ColoredBox(color: Color(0xFF0000FF)),
          ],
        ),
      ),
    );

    await tester.runAsync(() async {
      final snapshot = await capture(
        includeLayers: true,
        screenshotBoundary: key.currentContext!.findRenderObject(),
      );
      expect(
        (snapshot['nodes'] as List).any((n) => n['text'] == 'Profile capture'),
        isTrue,
      );
      expect(snapshot['atlas'], isA<String>());
      final codec = await ui.instantiateImageCodec(
        base64Decode(snapshot['image'] as String),
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final pixels = (await frame.image.toByteData())!;
          // A RenderView screenshot would be blue because of the sibling.
          expect(pixels.getUint32(pixels.lengthInBytes - 4), 0xFF0000FF);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    });
  });

  testWidgets('accepts a live frame without a resumed notification', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.expand());
    final binding = tester.binding;
    binding.resetInternalState();
    expect(binding.lifecycleState, isNull);
    final live = waitForSnapshotFrame();
    await tester.pump();
    await live;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final inactive = waitForSnapshotFrame();
    await tester.pump();
    await inactive;
    final pending = expectLater(waitForSnapshotFrame(), throwsStateError);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    await pending;
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
      await expectLater(waitForSnapshotFrame(), throwsStateError);
    }
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets(
    'captures visible Flutter bounds in logical pixels and excludes offstage geometry',
    (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              Positioned(
                left: 23,
                top: 42,
                child: SizedBox(
                  key: ValueKey('visible'),
                  width: 120,
                  height: 50,
                  child: Text('Hello FlutterLookin'),
                ),
              ),
              Offstage(
                child: SizedBox(key: ValueKey('hidden'), width: 10, height: 20),
              ),
            ],
          ),
        ),
      );
      final snapshot = (await tester.runAsync(capture))!;
      final nodes = snapshot['nodes'] as List;
      expect(nodes.first['parent'], -1);
      final visible = nodes.singleWhere(
        (n) => n['key'].toString().contains('visible'),
      );
      expect(visible['rect'], [23, 42, 120, 50]);
      expect(nodes.any((n) => n['key'].toString().contains('hidden')), isFalse);
      expect(nodes.any((n) => n['text'] == 'Hello FlutterLookin'), isTrue);
      expect(base64Decode(snapshot['image'] as String).take(4), [
        137,
        80,
        78,
        71,
      ]);
      expect(jsonEncode(snapshot), isNotEmpty);
    },
  );

  testWidgets(
    'FlutterBoost-style retained opaque overlays expose only the top container',
    (tester) async {
      final lower = OverlayEntry(
        opaque: true,
        maintainState: true,
        builder: (_) => const Text('cached route'),
      );
      final upper = OverlayEntry(
        opaque: true,
        maintainState: true,
        builder: (_) => const Text('current route'),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Overlay(initialEntries: [lower, upper]),
        ),
      );
      expect(find.text('cached route', skipOffstage: false), findsOneWidget);
      Future<List> texts() async =>
          ((await capture(includeImage: false))['nodes'] as List)
              .map((n) => n['text'])
              .whereType<String>()
              .toList();
      expect(await texts(), ['current route']);
      upper.remove();
      await tester.pump();
      expect(await texts(), ['cached route']);
      lower.remove();
      upper.dispose();
      lower.dispose();
    },
  );
}
