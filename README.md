# FlutterLookin

在 Mac 上检查 Android 和 iOS 应用中的 Flutter 页面：查看 Widget 树、截图、布局、源码位置和 3D 图层。两端都使用 Dart 采集。

![检查 Flutter 组件](docs/preview.png)

## 先做这两步

1. 打开 [FlutterLookin.app](dist/FlutterLookin.app)，或解压 [FlutterLookin.zip](dist/FlutterLookin.zip)。支持 macOS 13 及以上、Apple Silicon 和 Intel；应用使用临时签名，未进行 Apple 公证。
2. 在应用的 `pubspec.yaml` 中添加依赖，然后运行 `flutter pub get`。混合工程请添加到 **Flutter 模块**，路径按实际目录调整。要求 Dart 3.8+、Flutter 3.35+。

```yaml
dependencies:
  FlutterLookin:
    path: ../FlutterLookin
```

## Dart 接入（两端、所有模式共用）

Android 和 iOS 使用同一份代码。将 `MyApp` 替换为项目原来的根组件，保留已有初始化逻辑：

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:FlutterLookin/FlutterLookin.dart';

void main() {
  final screenshotKey = kProfileMode || kReleaseMode ? GlobalKey() : null;
  const app = MyApp();
  runApp(
    screenshotKey == null
        ? app
        : RepaintBoundary(key: screenshotKey, child: app),
  );
  FlutterLookin.start(
    enabled: true, // 内测示例：允许 Debug、Profile、Release 启动服务。
    screenshotKey: screenshotKey,
  );
}
```

`start()` 在 Debug / Profile 会同时注册快照扩展，无需再调用 `registerWith()`；Release 使用它启动的 HTTP 服务。Profile / Release 截图需要全屏 `RepaintBoundary`，示例已按模式自动添加。

**上述代码用于开发和内测。正式上架前，移除调用或将 `enabled` 改为 `kDebugMode || kProfileMode`，关闭 Release 检查服务**。

Dart 代码接好后，按下面的模式与平台补充权限并连接：

| 构建模式 | Android 额外配置与连接 | iOS 额外配置与连接 |
|---|---|---|
| [Debug](#debug-模式) | 网络权限、ADB 授权 → 选择 ADB 设备 | `_dartVmService._tcp`、本地网络权限 → 选择 VM 会话 |
| [Profile](#profile-和-release-模式) | 对应构建网络权限、ADB 授权 → 选择 ADB 设备 | 与 Debug 相同 → 选择 VM 会话 |
| [Release 内测](#profile-和-release-模式) | 对应构建网络权限、ADB 授权 → 选择 ADB 设备 | 输入 HTTP 地址；自动发现还需 `_flutterlookin._tcp` 和原生 Bonjour 插件 |

## Debug 模式

### Android 额外配置

1. **网络权限**：宿主的 `android/app/src/debug/AndroidManifest.xml` 需要 `INTERNET`（Flutter 项目通常已包含）：

   ```xml
   <manifest xmlns:android="http://schemas.android.com/apk/res/android">
       <uses-permission android:name="android.permission.INTERNET"/>
   </manifest>
   ```

2. **设备与运行**：启动模拟器，或连接已开启 USB 调试并授权的真机，运行 `flutter run --debug`。
3. **Mac 连接**：安装 Android SDK Platform-Tools，打开 Flutter 页面，在 Mac App 刷新并选择 ADB 设备。客户端自动读取 Dart 日志、转发端口并采集快照。无需 Kotlin 代码或额外 Gradle 依赖。

### iOS 额外配置

**发现权限**：实际宿主 target 的 Info.plist 需要以下配置。已有 `NSBonjourServices` 时合并数组，保留其他服务类型：

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>允许 FlutterLookin 发现并连接界面检查服务。</string>
<key>NSBonjourServices</key>
<array>
    <string>_dartVmService._tcp</string>
</array>
```

运行 `flutter run --debug`，无需安装 FlutterLookin 原生 pod。

- **模拟器**：在 Mac App 刷新，选择对应的 iOS 模拟器调试会话。
- **iPhone 真机**：Mac 安装 `brew install libusbmuxd`；手机连接并信任 Mac，允许本地网络访问。在 Mac App 刷新，选择设备的调试会话，客户端自动建立 `iproxy` 隧道。

Mac 客户端通过 macOS 自带的 `usbmuxd` 读取真机列表，连接真机无需安装 Xcode。通过 `lockdownd` 读取设备信息，列表显示手机名称和 iOS 版本，隐藏 `ProductType` 机型标识和 UDID。暂时无法读取时使用此前缓存的信息，首次读取失败才显示“iOS 设备”。端口转发仍需上述 `iproxy`。

## Profile 和 Release 模式

继续使用上面的通用 Dart 代码。运行 `flutter run --profile` 或 `flutter run --release`；Profile 建议在真机验证。Android Release 安装包也可用 `flutter build apk --release` 构建。

### Android 额外配置

**原生接入**：Android 只声明 Dart 插件，不需要额外的 Gradle 依赖或手动注册 Kotlin / Java 插件。

**网络权限**：在主 Manifest 中声明 `android.permission.INTERNET`，或分别在 `android/app/src/profile/AndroidManifest.xml` 与 `android/app/src/release/AndroidManifest.xml` 中声明。XML 写法与 Debug 相同，权限节点放在 `<manifest>` 内。

**连接**：Profile 和 Release 都保持 ADB 已授权，打开 Flutter 页面，在 Mac App 选择设备即可自动读取 Dart HTTP 地址并转发。自动识别失败时，用“输入链接”粘贴日志中的完整会话地址。

**Release 能看到设备但找不到会话**：`registerWith()` 在 Release 不会启动服务，`start()` 的 `enabled` 默认也是 `false`，因此必须像通用示例一样显式传入 `enabled: true` 和全屏截图边界的 `screenshotKey`。确认最终宿主 APK 含有 `INTERNET` 权限，并完整重建安装。自动发现依赖 `FlutterLookin • http://127.0.0.1:…/…/` 日志；若项目在 Release 重写 `debugPrint` 或通过 Zone 拦截 `print`，请保留该日志，或在内部菜单中读取 `await FlutterLookin.start(...)` 后的 `FlutterLookin.sessionUri`，再通过 Mac App 的“输入链接”连接。

### iOS 额外配置

**Profile**：与 iOS Debug 使用相同的 Info.plist 配置、设备准备和 Mac 会话选择方式，通过 VM 会话连接。无需 FlutterLookin 原生 pod。

**Release**：通过 HTTP 会话连接，可以手动输入地址，也可配置 Bonjour 自动发现。通用 Dart 代码中的 `start()` 已启动所需服务。

**手动连接（无需 FlutterLookin 原生 pod）**：

1. Mac 安装 `brew install libusbmuxd`，连接并信任 iPhone。
2. 从日志复制 `FlutterLookin • http://127.0.0.1:端口/随机路径/` 的完整地址。
3. 在 Mac App 选择 iPhone，点击“输入链接”粘贴地址；客户端自动使用 `iproxy` 转发。

看不到日志时，在内部调试菜单通过 `await FlutterLookin.start(...)` 后的 `FlutterLookin.sessionUri` 显示或复制地址。

**自动连接（可选）**：Release 自动发现需要完成以下三项原生配置。仅添加 Dart 依赖不会安装 Bonjour 插件。

**1. 安装原生 pod**。在 `ios/Podfile` 的应用 target 中、原有 `flutter_install_all_ios_pods` 后加入：

```ruby
pod 'FlutterLookin', :path => '../../FlutterLookin', :configurations => ['Release']
```

`:path` 相对于 Podfile，必须指向包含根目录 `FlutterLookin.podspec` 的仓库，按实际目录调整。该 pod 要求 iOS 13+。随后在 `ios` 目录运行 `pod install`（Bundler 工程使用 `bundle exec pod install`）。

**2. 注册原生 Flutter 插件**。在应用 target 的 Release Build Settings 中，将 `FLUTTERLOOKIN_BONJOUR` 加到 `SWIFT_ACTIVE_COMPILATION_CONDITIONS`，保留 `$(inherited)`。普通 Flutter 应用的 AppDelegate 注册方式如下；已有工程只合入条件导入和注册代码，保留现有初始化流程：

```swift
import Flutter
import UIKit
#if FLUTTERLOOKIN_BONJOUR
import FlutterLookin
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self) // 保留原有调用，不要重复注册。
#if FLUTTERLOOKIN_BONJOUR
    if let registrar = self.registrar(forPlugin: "FlutterLookinPlugin") {
      FlutterLookinPlugin.register(with: registrar)
    }
#endif
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
```

原生宿主、FlutterBoost 或自建 FlutterEngine 必须把插件注册到**启动 Dart HTTP 服务的同一个 Engine**，不能只注册到 AppDelegate 的其他 Engine。对应代码见 [原生 iOS 宿主接入](docs/ios-release-bonjour.md#原生-ios-应用嵌入-flutter-模块add-to-app)。自定义内测构建配置也要加入 Podfile 的 `:configurations`，并配置相同的 Swift 编译条件。

**3. 配置 Bonjour 权限**。在实际宿主 target 的 Info.plist 顶层 `<dict>` 中添加以下配置；已有 `NSBonjourServices` 时合并数组，保留 Debug / Profile 使用的 `_dartVmService._tcp`：

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>允许 FlutterLookin 发现并连接界面检查服务。</string>
<key>NSBonjourServices</key>
<array>
    <string>_dartVmService._tcp</string>
    <string>_flutterlookin._tcp</string>
</array>
```

完成后完整重建并安装 Release 包，热重载不能安装原生插件。手机与 Mac 需允许本地网络访问，并处于可进行 Bonjour 发现的网络中（通常同一 Wi-Fi）；设备仍需配对并信任 Mac，Mac 仍需 `iproxy`。在 Mac App 刷新并选择发现的 HTTP 会话即可连接。**缺少 pod、Engine 注册或 Info.plist 配置，都会影响自动发现**。手动 HTTP 连接无需这套 Bonjour 配置。更多宿主、Git 安装和排查方式见 [Bonjour 详细说明](docs/ios-release-bonjour.md)。

## 模式差异

| 能力 | Debug | Profile | Release |
|---|---|---|---|
| Widget 树、布局、截图、图层预览 | 支持 | 支持 | 支持 |
| 全屏 `RepaintBoundary` + `screenshotKey` | 可选 | 必需 | 必需 |
| 源码位置与诊断属性 | 取决于构建保留的数据 | 取决于构建保留的数据 | 不提供 Inspector 源码位置和调试属性 |

`--obfuscate` 会影响 Release 的类型名和按名称筛选根节点。

## 连接问题与混合工程

- **找不到 Android 设备**：检查 USB 调试授权与 `adb devices`。Mac 客户端会查找常见 SDK 路径以及 `ANDROID_HOME`、`ANDROID_SDK_ROOT`。
- **首次接入或从旧版迁移**：运行 `flutter pub get` 后停止并重新运行应用；旧版 Android 原生协调器已移除，需重新构建并安装宿主，清理之前手动加入的 FlutterLookin Gradle 依赖与原生注册。iOS 新增 pod 或修改原生注册后，也必须完整重建。
- **截图失败**：Profile / Release 的 `RepaintBoundary` 必须覆盖整个 Flutter 视图，且 `screenshotKey` 要指向这个边界；仅包住某个局部组件无效。等待页面首帧绘制完成，保持页面前台可见后再采集。
- **有设备但没有会话**：确认应用已启动对应的 Dart 入口，页面在前台，调试器未暂停。Android 必须调用 `start()`；iOS Debug / Profile 需要注册快照扩展。
- **地址或端口变化**：HTTP 默认端口为 `47175`，占用时自动换端口。始终使用日志中的完整地址，包含随机路径和末尾 `/`；应用重启或热重启后重新连接。该地址是数据服务入口，没有网页预览。
- **已手动转发端口**：选择“本机直连 · iOS / 已转发”，输入将端口替换为本机端口后的地址。iOS VM 连接也可输入完整本机 `ws://…/ws` 地址。
- **混合工程／FlutterBoost**：依赖和初始化放在 Flutter 模块，截图边界包住该模块的整个 Flutter 页面。每个 Isolate 只采集自己的第一个 RenderView；多 Engine 分别启动服务并连接对应地址，不能通过一个入口自动切换。
- **原生内容**：不采集原生组件树或原生遮挡；PlatformView 的原生像素可能缺失。FlutterBoost 会跳过非活动 Overlay 分支，过渡动画完成后再刷新。

`await FlutterLookin.stop()` 关闭当前 Isolate 的 HTTP 服务；`FlutterLookin.sessionUri` 在服务开启后返回地址，关闭后返回 `null`。

## 示例与更多说明

在 `example` 目录运行 `flutter pub get` 和 `flutter run --debug`。默认示例已包含 Profile／Release 截图边界与显式启用代码；可改用 `flutter run --profile` 或 `flutter run --release`。

- [Mac 操作、3D 图层、测量与导航根设置](docs/mac-usage.md)
- [iOS Release Bonjour 自动发现与原生宿主配置](docs/ios-release-bonjour.md)
- [构建和验证](docs/development.md)

快照、日志和会话地址可能包含页面文字、属性值及源码路径，仅在可信的开发、内测环境使用。采集会读取诊断属性并重绘部分图层，`CustomPainter.paint` 应保持无副作用；复杂裁剪、滤镜和原生纹理的预览可能存在偏差。
