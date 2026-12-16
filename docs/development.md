# 构建和验证

[返回接入说明](../README.md)

在仓库根目录执行以下命令。

```sh
flutter pub get
sh tool/check.sh
sh macos/check.sh
bash macos/build.sh
# 可选，传入本地 FlutterBoost 5.0.2 源码路径
sh tool/boost_check.sh /path/to/flutter_boost
```

可运行 `flutter test --no-pub --dart-define=FLUTTERLOOKIN_TRANSFORM_FIXTURE=/tmp/pv-transform.json test/transform_test.dart` 生成变换场景，作为 `macos/test.sh` 的第三个参数。

可运行 `flutter test --no-pub --dart-define=FLUTTERLOOKIN_TAB_FIXTURE=/tmp/pv-tabs.json test/tab_layers_test.dart` 生成 RTL 标签栏快照，作为 `macos/test.sh` 的第二个参数。

Mac 交互回归测试使用 `example/lib/layers.dart` 页面，在客户端按 ⌘S 保存快照后运行 `bash macos/test.sh /path/to/FlutterLookin.json`。测试涵盖共享 RenderObject 的独立深度、文字透明度、测量视角稳定性、深树滚动、分栏拖动、间距、隐藏和聚焦恢复。
