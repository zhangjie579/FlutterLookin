import 'dart:convert';
import 'dart:io';
import 'package:FlutterLookin/src/snapshot.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Header extends SliverPersistentHeaderDelegate {
  @override
  double get minExtent => 54;
  @override
  double get maxExtent => 54;
  @override
  bool shouldRebuild(_Header oldDelegate) => false;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => const SizedBox.expand(
    child: ColoredBox(
      color: Color(0xff18191c),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10),
        child: TabBar(
          isScrollable: true,
          labelStyle: TextStyle(fontFamily: "TabPreview", fontSize: 16),
          labelColor: Colors.orange,
          unselectedLabelColor: Colors.white,
          tabs: [
            Tab(text: 'Home'),
            Tab(text: 'News'),
            Tab(text: 'More'),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'element identity survives keyed moves without sharing wrapper IDs',
    (tester) async {
      Widget rows(List<String> keys) => Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            for (final key in keys)
              KeyedSubtree(key: ValueKey(key), child: Text(key)),
          ],
        ),
      );
      Future<Map<String, String>> collect() async {
        final nodes = (await capture(includeImage: false))['nodes'] as List;
        return {
          for (final n in nodes)
            if (n['name'] == 'Text')
              n['text'] as String: n['elementId'] as String,
        };
      }

      await tester.pumpWidget(rows(['A', 'B']));
      final old = await collect();
      expect(old.values.toSet(), hasLength(2));
      await tester.pumpWidget(rows(['B', 'A']));
      expect(await collect(), old);
    },
  );

  testWidgets('pinned RTL tabs retain their internal glyphs', (tester) async {
    const font = String.fromEnvironment("FLUTTERLOOKIN_TAB_FONT");
    if (font.isNotEmpty) {
      await tester.runAsync(() async {
        final loader = FontLoader("TabPreview");
        loader.addFont(
          Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
        );
        await loader.load();
      });
    }
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: DefaultTabController(
            length: 3,
            child: Material(
              child: CustomScrollView(
                slivers: [
                  SliverPersistentHeader(pinned: true, delegate: _Header()),
                  const SliverFillRemaining(
                    child: TabBarView(
                      children: [SizedBox(), SizedBox(), SizedBox()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final snapshot = await tester.runAsync(() => capture(includeLayers: true));
    final nodes = (snapshot!['nodes'] as List).cast<Map>();
    final tabs = nodes.where((n) => n['name'] == 'Tab').toList();
    expect(tabs, hasLength(3));
    for (final tab in tabs) {
      final index = nodes.indexOf(tab);
      final subtree = nodes
          .skip(index + 1)
          .takeWhile((n) => n['parent'] >= index);
      expect(
        subtree.any((n) => n['name'] == 'RichText' && n['solo'] != null),
        isTrue,
      );
    }
    const path = String.fromEnvironment('FLUTTERLOOKIN_TAB_FIXTURE');
    if (path.isNotEmpty) File(path).writeAsStringSync(jsonEncode(snapshot));
  });
}
