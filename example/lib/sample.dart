import 'package:flutter/material.dart';

class Sample extends StatefulWidget {
  const Sample({super.key});
  @override
  State<Sample> createState() => _SampleState();
}

class _SampleState extends State<Sample> {
  int count = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('FlutterLookin / Android')),
    body: Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const FlutterLogo(size: 88),
              const SizedBox(height: 20),
              Text('Flutter 快照 · $count', key: const ValueKey('counter')),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => setState(() => count++),
                child: const Text('增加计数'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
