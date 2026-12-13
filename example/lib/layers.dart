import 'package:FlutterLookin/FlutterLookin.dart';
import 'package:flutter/material.dart';

void main() {
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ZpContainerContextScope(
        child: ZpSizeScalerScope(child: PixelFitScope(child: LayerGallery())),
      ),
    ),
  );
  FlutterLookin.start();
}

class LayerGallery extends StatelessWidget {
  const LayerGallery({super.key});
  static const labels = [
    '群聊测试页面',
    '贵族商城',
    '好友星标测试页面',
    '直播排行榜',
    '小喇叭',
    '星计划',
    'ApiTestPage',
    '动态集合页',
    'Text',
    '任务中心',
    'Avatar',
    '签到分享',
    '邀请好友',
    '系统 / Pet',
    '反馈充值',
    '修改性别',
    '昨日财富榜荣耀',
    '计分板',
    '用户资料',
    '更多设置',
  ];

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.white,
    child: SafeArea(
      child: Column(
        children: [
          const ColoredBox(
            color: Color(0xff242128),
            child: SizedBox(
              height: 54,
              child: Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.arrow_forward, color: Colors.white),
                ),
              ),
            ),
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              padding: const EdgeInsets.all(12),
              childAspectRatio: 2.65,
              children: [for (final label in labels) GalleryButton(label)],
            ),
          ),
        ],
      ),
    ),
  );
}

class GalleryButton extends StatelessWidget {
  const GalleryButton(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xffffc43d),
      borderRadius: BorderRadius.circular(26),
    ),
    alignment: Alignment.center,
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 15,
        color: Color(0xff423115),
        decoration: TextDecoration.none,
      ),
    ),
  );
}

// Regression page for multiple Elements backed by one RenderObject.
abstract class _PassThrough extends StatelessWidget {
  const _PassThrough({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class ZpContainerContextScope extends _PassThrough {
  const ZpContainerContextScope({required super.child, super.key});
}

class ZpSizeScalerScope extends _PassThrough {
  const ZpSizeScalerScope({required super.child, super.key});
}

class PixelFitScope extends _PassThrough {
  const PixelFitScope({required super.child, super.key});
}
