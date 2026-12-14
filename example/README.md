# androidFlutterLookin 示例

- `flutter run --debug` 同时启用 Kotlin 与 Dart 入口。
- `flutter run --debug -t lib/native.dart` 只启动自动注册的 Kotlin 入口。
- 启动后可执行 `adb shell am start -n com.example.flutterlookin_demo/.HybridActivity` 进入双 Engine 示例。Cache B 可摘下并重新挂载缓存引擎，Native cover 会打开原生覆盖层。点击覆盖层返回。

详见[接入与验证](../README.md)。
