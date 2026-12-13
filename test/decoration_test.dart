import 'dart:convert';
import 'dart:ui' as ui;
import 'package:FlutterLookin/src/snapshot.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Green extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff00ff00),
    );
  }

  @override
  bool shouldRepaint(_Green oldDelegate) => false;
}

void main() {
  testWidgets(
    'decoration and custom paint exclude children and Stack siblings',
    (tester) async {
      final bytes = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(const Color(0xff0000ff), BlendMode.src);
        final pic = recorder.endRecording();
        final image = await pic.toImage(4, 4);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        pic.dispose();
        return data!.buffer.asUint8List();
      });
      final provider = MemoryImage(bytes!);
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(),
        ),
      );
      await tester.runAsync(
        () => precacheImage(provider, tester.element(find.byType(SizedBox))),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(
              dimension: 40,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: Opacity(opacity: 0.5, child: Image(image: provider)),
                  ),
                  ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2),
                      child: Container(),
                    ),
                  ),
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      image: DecorationImage(image: provider, fit: BoxFit.fill),
                    ),
                    child: CustomPaint(
                      painter: _Green(),
                      child: const ColoredBox(color: Color(0xffff0000)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final data = await tester.runAsync(
        () => capture(includeLayers: true, includeImage: false),
      );
      final nodes = (data!['nodes'] as List).cast<Map>();
      expect(
        nodes.singleWhere((n) => n['name'] == 'Container')['solo'],
        isNull,
      );
      final boxes = nodes.where((n) => n['name'] == 'DecoratedBox').toList();
      expect(boxes.last['details']['decorationImage'], 'MemoryImage');
      final pixels = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          base64Decode(data['atlas'] as String),
        );
        final image = (await codec.getNextFrame()).image;
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        int center(Map n) {
          final r = n['solo'] as List<int>;
          return bytes!.getUint32(
            4 * ((r[1] + r[3] ~/ 2) * image.width + r[0] + r[2] ~/ 2),
          );
        }

        final result = [
          center(nodes.singleWhere((n) => n['name'] == 'RawImage')),
          center(boxes.first),
          center(boxes.last),
          center(nodes.singleWhere((n) => n['name'] == 'CustomPaint')),
        ];
        image.dispose();
        codec.dispose();
        return result;
      });
      expect(pixels, [0x0000ff80, 0, 0x0000ffff, 0x00ff00ff]);

      // Twenty full screen layers exceed the old 2048 x 4096 atlas.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (var i = 0; i < 20; i++)
                Positioned.fill(
                  child: Opacity(
                    opacity: 0.5,
                    child: Image(image: provider, fit: BoxFit.cover),
                  ),
                ),
              const ColoredBox(color: Color(0xffff0000)),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final crowded = await tester.runAsync(
        () => capture(includeLayers: true, includeImage: false),
      );
      final images = (crowded!['nodes'] as List).cast<Map>().where(
        (n) => n['name'] == 'RawImage',
      );
      expect(images, hasLength(20));
      expect(images.every((n) => n['solo'] != null), isTrue);
      expect(crowded['atlas'], isNotNull);
    },
  );
}
