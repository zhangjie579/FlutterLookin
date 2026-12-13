import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:FlutterLookin/src/snapshot.dart';

class NavigatorExt extends StatelessWidget {
  const NavigatorExt(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 180,
      height: 64,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xffffc43d),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Center(child: Text(name)),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'top navigator selection, complete rounded background and separate glyphs',
    (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [NavigatorExt('behind'), NavigatorExt('front')],
          ),
        ),
      );
      final original = await capture(includeImage: false, rootName: 'NoMatch');
      expect(
        (original['nodes'] as List).where((n) => n['name'] == 'NavigatorExt'),
        hasLength(2),
      );
      final nodes = original['nodes'] as List;
      final wrappers = nodes.where((n) => n['name'] == 'NavigatorExt');
      expect(wrappers.map((n) => n['renderId']).toSet(), hasLength(2));
      for (final wrapper in wrappers) {
        final child = nodes[nodes.indexOf(wrapper) + 1];
        expect(wrapper['renderId'], isNotNull);
        expect(wrapper['renderId'], child['renderId']);
      }
      final captured = await tester.runAsync(() async {
        final snapshot = await capture(
          includeImage: false,
          includeLayers: true,
          rootName: 'NavigatorExt',
        );
        final codec = await ui.instantiateImageCodec(
          base64Decode(snapshot['atlas'] as String),
        );
        final image = (await codec.getNextFrame()).image;
        final bytes = (await image.toByteData())!;
        final nodes = snapshot['nodes'] as List;
        final box =
            nodes.firstWhere((n) => n['name'] == 'DecoratedBox')['solo']
                as List<int>;
        int alpha(int x, int y) =>
            bytes.getUint8(4 * ((box[1] + y) * image.width + box[0] + x) + 3);
        expect(alpha(0, 0), 0);
        expect(alpha(box[2] ~/ 2, box[3] ~/ 2), 255);
        final glyph =
            nodes.firstWhere((n) => n['name'] == 'RichText')['solo']
                as List<int>;
        final coverage = <int>{};
        for (var y = 0; y < glyph[3]; y++) {
          for (var x = 0; x < glyph[2]; x++) {
            final pixel = (glyph[1] + y) * image.width + glyph[0] + x;
            coverage.add(bytes.getUint8(4 * pixel + 3));
          }
        }
        expect(coverage, contains(0));
        expect(coverage.any((alpha) => alpha > 0), isTrue);
        image.dispose();
        codec.dispose();
        return nodes;
      });
      expect(captured!.first['parent'], -1);
      expect(captured.first['name'], 'Center');
      expect(captured.where((n) => n['text'] != null).map((n) => n['text']), [
        'front',
      ]);
      expect(
        captured.any((n) => n['name'] == 'RichText' && n['solo'] != null),
        true,
      );
    },
  );
}
