import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:FlutterLookin/src/snapshot.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Split extends CustomPainter {
  const _Split();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff1366e8),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width / 2, size.height),
      Paint()..color = const Color(0xffed412f),
    );
  }

  @override
  bool shouldRepaint(_Split oldDelegate) => false;
}

class _Triangle extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..addPolygon([
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
    ], true);
  @override
  bool shouldReclip(_Triangle oldClipper) => false;
}

void main() {
  testWidgets(
    'projected paint and corners agree for nested matrices, fitting, clips and filters',
    (tester) async {
      Widget split(String name) => SizedBox(
        width: 120,
        height: 60,
        child: CustomPaint(key: ValueKey(name), painter: const _Split()),
      );
      Widget tile(double x, double y, Widget child) =>
          Positioned(left: x, top: y, child: child);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              tile(
                60,
                60,
                Transform.rotate(angle: math.pi / 4, child: split('rotate')),
              ),
              tile(
                260,
                60,
                Transform.flip(flipX: true, child: split('mirror')),
              ),
              tile(
                460,
                60,
                Transform(transform: Matrix4.skewX(0.32), child: split('skew')),
              ),
              tile(
                620,
                60,
                Transform.translate(
                  offset: const Offset(6, 8),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.004)
                      ..rotateY(0.65),
                    child: split('perspective'),
                  ),
                ),
              ),
              tile(60, 190, ClipOval(child: split('oval'))),
              tile(
                260,
                190,
                ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: split('round'),
                ),
              ),
              tile(
                460,
                190,
                ClipPath(clipper: _Triangle(), child: split('path')),
              ),
              tile(
                640,
                190,
                RotatedBox(quarterTurns: 1, child: split('quarter')),
              ),
              tile(
                60,
                340,
                SizedBox(
                  width: 180,
                  height: 65,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: split('fit'),
                  ),
                ),
              ),
              tile(
                260,
                340,
                Opacity(
                  opacity: 0.5,
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.mode(
                      Color(0xff00ff00),
                      BlendMode.srcIn,
                    ),
                    child: split('color'),
                  ),
                ),
              ),
              tile(
                460,
                340,
                ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                  child: split('blur'),
                ),
              ),
              tile(
                260,
                450,
                const Opacity(
                  key: ValueKey('overlap'),
                  opacity: 0.5,
                  child: SizedBox(
                    width: 120,
                    height: 60,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Color(0xffff0000)),
                        ColoredBox(color: Color(0xff0000ff)),
                      ],
                    ),
                  ),
                ),
              ),
              tile(60, 450, split('under')),
              tile(
                60,
                450,
                ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                    child: const SizedBox(width: 120, height: 60),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final snapshot = (await tester.runAsync(
        () => capture(includeLayers: true),
      ))!;
      final nodes = (snapshot['nodes'] as List).cast<Map>();
      Map node(String name) =>
          nodes.singleWhere((n) => n['key'] == ValueKey(name).toString());
      final atlas = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          base64Decode(snapshot['atlas'] as String),
        );
        final image = (await codec.getNextFrame()).image;
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        final width = image.width;
        image.dispose();
        codec.dispose();
        return (width, bytes!);
      });
      int pixel(Map n, double u, double v) {
        final s = n['solo'] as List<int>;
        return atlas!.$2.getUint32(
          ((s[1] + (v * s[3]).floor()) * atlas.$1 + s[0] + (u * s[2]).floor()) *
              4,
        );
      }

      for (final name in [
        'rotate',
        'mirror',
        'perspective',
        'skew',
        'quarter',
        'fit',
      ]) {
        final n = node(name);
        final box = tester.renderObject<RenderBox>(find.byKey(ValueKey(name)));
        final rect = n['rect'] as List<double>;
        expect(n['matrix4'], hasLength(16));
        expect(n['corners'], hasLength(4));
        for (final x in [30.0, 90.0]) {
          final p = box.localToGlobal(Offset(x, 30));
          expect(
            pixel(n, (p.dx - rect[0]) / rect[2], (p.dy - rect[1]) / rect[3]),
            x == 30 ? 0xed412fff : 0x1366e8ff,
            reason: name,
          );
        }
      }
      for (final name in ['rotate', 'oval', 'round', 'path']) {
        expect(pixel(node(name), 0.98, 0.98), 0, reason: name);
        expect(pixel(node(name), 0.35, 0.45), isNot(0), reason: name);
      }
      expect(pixel(node('color'), 0.3, 0.5), 0x00ff0080);
      for (final n in [
        node('blur'),
        nodes.singleWhere((n) => n['name'] == 'BackdropFilter'),
      ]) {
        final middle = pixel(n, 0.50, 0.5);
        expect(middle >> 24, inInclusiveRange(50, 200));
        expect((middle >> 8) & 255, inInclusiveRange(60, 200));
      }
      expect(pixel({'solo': node('overlap')['group']}, 0.5, 0.5), 0x0000ff80);
      const path = String.fromEnvironment('FLUTTERLOOKIN_TRANSFORM_FIXTURE');
      if (path.isNotEmpty) File(path).writeAsStringSync(jsonEncode(snapshot));
    },
  );
}
