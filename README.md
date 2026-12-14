# FlutterLookin

在 Mac 上检查 Android 和 iOS 应用中的 Flutter 页面。左侧展示 Widget 树，中间在截图上选取组件，右侧显示 Element、RenderObject、源码位置、逻辑坐标与属性。所有操作只读，Android 原生 View 不进入组件树。

![检查 Flutter 组件](docs/native-preview.png)

## 安装 FlutterLookin

打开 [FlutterLookin.app](dist/FlutterLookin.app)，或解压 [FlutterLookin.zip](dist/FlutterLookin.zip)。一个 Mac 客户端即可检查 Android 和 iOS。Flutter 插件的包名是 `FlutterLookin`，公开类名是 `FlutterLookin`。

| 目标 | 应用端初始化 | Mac 端连接 |
|---|---|---|
| Android 模拟器或真机 | 添加插件后完整构建 Debug 应用，原生服务自动启动 | 选择 ADB 设备，自动转发到前台应用 |
| iOS 模拟器 | 在 `runApp()` 后调用 `FlutterLookin.registerWith()` 或沿用 `FlutterLookin.start()` | 选择模拟器调试会话 |
| iPhone 真机 | 同上，并允许本地网络访问 | 连接并信任 Mac，安装 Xcode 和 `iproxy` 后选择设备 |

支持 macOS 13 及以上、Apple Silicon 和 Intel。应用使用本机临时签名，未进行 Apple 公证。Android 连接需要 Android SDK Platform-Tools 的 adb，默认查找 `~/Library/Android/sdk/platform-tools`、Homebrew 安装路径及 `ANDROID_HOME`、`ANDROID_SDK_ROOT`。

## 快速接入

### 1. 添加 Flutter 依赖

在现有 Flutter 应用或混合工程的 **Flutter 模块** `pubspec.yaml` 中添加本地依赖，路径按实际目录调整：

```yaml
dependencies:
  FlutterLookin:
    path: ../FlutterLookin
```

在该 Flutter 应用或模块目录运行：

```sh
flutter pub get
```

首次添加或更新原生插件后，需要停止应用并完整重编对应构建模式的宿主，热重载或热重启不能替代原生插件注册。混合工程还需重新构建并安装 Android 宿主。工程要求及仅 Gradle 接入方式见下方“接入现有 Flutter 工程或混合模块”。

### 2A. Android 自动接入

保留现有 `main()` 即可，无需添加 `FlutterLookin.start()`。Flutter 自动注册插件，Android Debug 构建自动启动 `47176` 服务。

1. 启动 Android 模拟器，或连接已开启 USB 调试并授权的真机。
2. 完整构建并运行 Debug 应用：纯 Flutter 工程执行 `flutter run --debug`；混合工程运行 Android 宿主的 Debug 构建，并打开 Flutter 页面。
3. 在 Mac 打开 `dist/FlutterLookin.app`，刷新设备列表并选择目标设备。客户端会读取 `FlutterLookin` 日志中的会话地址并自动建立 ADB 端口转发。
4. 连接后刷新快照，即可查看当前可见 Flutter 页面。

本仓库示例可直接运行 `cd example`、`flutter pub get`、`flutter run --debug -t lib/native.dart`，验证不调用 Dart 初始化的接入方式。

### 2B. iOS 注册调试扩展

在 Flutter 入口中导入插件，保留项目原有的初始化代码和根组件。

```dart
import 'package:flutter/widgets.dart';
import 'package:FlutterLookin/FlutterLookin.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
  FlutterLookin.registerWith();
}
```

如果已有 `FlutterLookin.start()`，它也会注册扩展，无需重复调用。启动 Debug 应用后，在 FlutterLookin 顶部选择设备或会话。客户端会验证 VM WebSocket 和 `ext.flutterlookin.snapshot`，同一设备上的同一进程只显示一次。

### 2C. iOS 原生宿主安装与注册

根目录 `FlutterLookin.podspec` 支持原生宿主通过 Git 安装，`ios/FlutterLookin.podspec` 复用该配置并适配 Flutter podhelper 的安装路径。两种入口都安装 Objective-C 实现 `ios/Classes/FlutterLookinPlugin.h` 和 `FlutterLookinPlugin.m`。该原生类负责 Release 的 Bonjour HTTP 广播，Dart 通过 `dev.flutterlookin/discovery` MethodChannel 调用。Debug / Profile 不调用此广播，继续使用原来的 VM Service 连接方式。

以下步骤适用于使用 CocoaPods 的项目。依赖需要先加到 Flutter 应用或 Flutter 模块的 `pubspec.yaml`，不能仅在原生 Podfile 引入此 pod 后就开始采集。组件树、截图和 HTTP 服务仍由 Flutter 中的 Dart 初始化代码提供。

#### 普通 Flutter 应用

在 Flutter 项目根目录执行：

```sh
flutter pub get
cd ios
pod install
open Runner.xcworkspace
```

如果项目通过 Bundler 管理 CocoaPods，请用 `bundle exec pod install`。用 Xcode 打开 `.xcworkspace`，选择目标模式完整构建，或返回 Flutter 项目根目录执行 `flutter run --release`。新增原生代码不能通过热重载安装。

Flutter 的 Podfile helper 会根据插件声明自动安装此 pod，**无需在 Podfile 手写 `pod 'FlutterLookin'`，也无需复制原生源码**。保留宿主原有的插件注册调用即可，本仓库示例的 AppDelegate 如下：

```swift
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
```

如果项目已经调用过 `GeneratedPluginRegistrant.register`，请沿用原有注册流程，不要重复注册。不要修改自动生成的 GeneratedPluginRegistrant 文件。Release 初始化和 Info.plist 配置见下方“iOS Release Bonjour 自动连接”。

#### 原生 iOS 应用嵌入 Flutter 模块（add-to-app）

1. 在 **Flutter 模块** 的 `pubspec.yaml` 添加 FlutterLookin 依赖，并在模块目录执行 `flutter pub get`。
2. 在 **原生 iOS 宿主** 的 Podfile 中，沿用 Flutter 模块的 podhelper 接入。如果尚未接入，可按下面的示意补齐路径与 target。
3. 在原生宿主目录执行 `pod install`，打开宿主的 `.xcworkspace` 完整构建。
4. 将下方 Bonjour 权限和服务类型加到 **原生宿主应用 target 实际使用的 Info.plist**。Flutter 模块的配置不能替代宿主配置。
5. 在实际运行 Flutter Dart 入口的 Engine 上注册生成的插件，随后打开 Flutter 页面。Dart 入口仍需调用上述 `FlutterLookin.start` 并传入全屏截图 key。

下面是原生宿主 Podfile 的 Flutter 部分示意。请合并到现有 Podfile，保留工程已有的 pods、target 和安装钩子。路径以原生宿主目录为基准。

```ruby
flutter_application_path = '../my_flutter'
load File.join(flutter_application_path, '.ios', 'Flutter', 'podhelper.rb')

target 'MyNativeApp' do
  install_all_flutter_pods(flutter_application_path)
end

post_install do |installer|
  flutter_post_install(installer) if defined?(flutter_post_install)
end
```

对于自行创建 FlutterEngine 的 Swift 宿主，插件要注册到 **同一个 Engine**。把注册调用放进已有的 Engine 初始化位置，不要额外创建一个用于注册的 Engine：

```swift
import Flutter
import FlutterPluginRegistrant

// flutterEngine 是宿主已有的、运行 Flutter 页面的 Engine。
flutterEngine.run()
GeneratedPluginRegistrant.register(with: flutterEngine)
```

如果引擎已由宿主、FlutterBoost 或其他集成层注册全部插件，应沿用其注册流程。多 Engine 场景下，每个启用检查服务的 Engine 都需要原生插件注册，HTTP 采集仍局限于启动服务的 Isolate，不会自动切换到其他 Engine。

如果宿主使用预编译 XCFramework 集成，请在 Flutter 模块更新依赖后，按现有流程重新运行 `flutter build ios-framework` 并更新相应模式的全部 Flutter 框架和插件产物。宿主需要链接、按产物要求嵌入新增的 FlutterLookin 原生框架，同时更新生成的插件注册产物，不能继续使用添加插件之前的旧框架。Info.plist 和 Engine 注册要求相同。

#### 预编译 Flutter 宿主通过 Git 安装原生插件

宿主使用预编译 Flutter 框架时，可在原生 Podfile 的应用 target 中直接声明：

```ruby
pod "FlutterLookin",
    :git => "https://github.com/zhangjie579/FlutterLookin",
    :commit => "<包含根目录 FlutterLookin.podspec 的提交 SHA>",
    :configurations => $configurations_develop
```

Git 依赖要求仓库根目录存在 `FlutterLookin.podspec`。原来的 `cdbe940d10636d50dc63233277651826eefd813a` 尚未包含根目录文件，不能用于这种安装方式，需要先提交并推送本次改动，再填入新的完整提交 SHA。宿主的 `$configurations_develop` 应包含需要检查的内测构建配置。

执行宿主项目的 `pod install` 后，在实际运行 Flutter 页面的 Engine 上注册原生插件。以下为 Swift 宿主示例，插件本身使用 Objective-C 实现：

```swift
import FlutterLookin

if !flutterEngine.hasPlugin("FlutterLookinPlugin"),
   let registrar = flutterEngine.registrar(forPlugin: "FlutterLookinPlugin") {
  FlutterLookinPlugin.register(with: registrar)
}
```

这是安装原生 Bonjour 广播的方式，Flutter 模块中的 Dart 依赖、`FlutterLookin.start`、全屏截图 key 和宿主 Info.plist 配置仍需保留。原生 pod 本身不采集 Flutter 组件树。若已经通过 `install_all_flutter_pods` 从源码安装该插件，请沿用 podhelper 自动安装方式，避免再声明另一个 Git 来源。Sawa 宿主可按现有 `$enableFlutterDebug` 分支区分这两种安装方式。

#### 确认安装是否生效

- 宿主 `Podfile.lock` 应出现 `FlutterLookin`。自动注册方式下，生成的插件注册代码应包含 `FlutterLookinPlugin`；Git 手动接入方式下，由宿主注册到实际 Engine。
- Release 启动后若日志出现 `MissingPluginException`，检查是否已完整安装原生插件，以及插件是否注册到了实际运行 Dart 的 Engine。
- 若日志提示缺少 `NSBonjourServices` 或 `NSLocalNetworkUsageDescription`，检查实际宿主 target 的 Info.plist。未完成 Bonjour 配置时 HTTP 服务仍可手动连接。

### 可选的 Dart HTTP 入口

在 `runApp()` 后调用 `FlutterLookin.start()` 可以额外启动 Dart HTTP 服务，默认端口为 `47175`。请求的端口被占用时，服务会自动改用系统分配的空闲端口，并在日志中输出实际会话地址。Android 上，FlutterLookin 优先连接原生服务。如果只发现 Dart 服务或原生服务首次采集失败，客户端会尝试已发现的 Dart 入口。要指定入口，请点击“输入链接”并粘贴日志中的完整 HTTP 地址。

Android Debug 的 Dart HTTP 服务默认仍通过原生协调器采集。使用 `FlutterLookin.start(dartOnly: true)` 可以强制纯 Dart 采集。`await FlutterLookin.stop()` 只关闭当前 Dart HTTP 服务。默认仅在 Debug 启用；显式传入 `enabled: true` 可以允许其他构建启动 Dart 入口，实际采集能力见下方“构建模式与风险”。

## 工作原理

1. Flutter 应用内的 Dart 插件在每个 Engine 的根 Isolate 注册 `ext.flutterlookin.snapshot` 和 `ext.flutterlookin.layout`。采集发生在已绘制的一帧之后，从当前 `Element` 树遍历在场节点，读取 Widget 诊断属性、关联的 `RenderObject`、布局尺寸、全局变换与裁剪轮廓。它通过 Flutter 的 Inspector 序列化接口读取有条件提供的源码创建位置，不修改应用 Widget 树。
2. 截图来自 Flutter 的合成层；独立图层图集通过重绘支持的装饰、文字和图片生成。Mac 客户端拿到 JSON、截图和图集后，在本机完成选中、隐藏、3D 展开和测量，不向应用发送点击或修改指令。图集会再次调用部分 `CustomPainter.paint`，因此 `paint` 应保持无副作用。
3. Android Debug 包额外包含非导出的 `ContentProvider`、回环 HTTP 服务和原生协调器。协调器定位前台可见的 `FlutterView` / Engine，读取 VM Service 上的布局扩展，连接受占用时改走同一 Engine 的 `MethodChannel`，并合成原生遮挡信息与截图。未装 Dart 插件时可回退到 Flutter 标准 Inspector，但布局能力有限。
4. iOS 走纯 Dart 快照。Mac 通过 Debug VM Service 扩展连接，或连接可选的 Dart HTTP 入口。真机使用 `iproxy` 转发；Android 使用 ADB 转发。HTTP 服务只绑定设备的 `127.0.0.1`，使用随机会话路径；地址及导出的 JSON 均可能包含界面文字、属性值和源码路径。

采集是按需快照，不持续同步。动画期间布局与截图可能相差一帧。原生 View 不进入 Flutter 组件树；Android 的原生遮挡和 PlatformView 画面也可能不完整。

## 构建模式与风险

### 在 Profile 和 Release 包中检查页面

插件默认只在 Debug 启用。以下内测示例通过 `enabled: true` 在所有模式开启服务。Profile 和 Release 使用纯 Dart 采集。用一个全屏 `RepaintBoundary` 包裹原来的根组件，并把同一个 `GlobalKey` 传给插件。截图使用 Flutter 的 `RenderRepaintBoundary.toImage()`，因此不依赖仅在 Debug 可用的 `debugLayer`。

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
    enabled: true,
    screenshotKey: screenshotKey,
  );
}
```

- **Android** 用 `flutter run --profile` 在真机启动。宿主的 Profile Manifest 需要 `android.permission.INTERNET`。在 Mac 客户端选择 ADB 设备，或从 `flutter:I` 日志复制完整的 HTTP 地址到“输入链接”。
- **iOS** 用 `flutter run --profile` 在真机启动。允许本地网络访问后，在 Mac 端选择对应的 VM Service 会话。只使用 VM Service 时也可调用 `FlutterLookin.registerWith(enabled: kProfileMode || kDebugMode, screenshotKey: screenshotKey)`，省略 HTTP 入口。
- Profile 支持当前 Isolate 的 Widget 树、截图、点选和图层预览。源码位置和诊断属性取决于 Flutter 构建保留的数据。Android 的多 Engine 切换、原生遮挡检测和 PlatformView 合成仍由 Debug 原生服务提供。

#### Release 内测包

本仓库的 `example/lib/main.dart` 已按上例接入。进入 `example`，运行 `flutter run --release` 或 `flutter build apk --release`，无需额外编译参数。仅希望在 Release 开启 HTTP 服务时可传 `enabled: kReleaseMode`。**正式上架时请移除该调用或改用 `enabled: kDebugMode || kProfileMode`**，避免暴露界面内容。

Release 需要调用 `FlutterLookin.start`，单独调用 `registerWith` 无效。服务仅监听设备回环地址，使用日志中以 `FlutterLookin • http://127.0.0.1` 开头的完整地址（含随机路径）。

- Android 宿主需要在主 Manifest 或 `android/app/src/release/AndroidManifest.xml` 中声明 `<uses-permission android:name="android.permission.INTERNET"/>`。在 Mac 端选择 ADB 设备，或按日志提示执行 `adb forward` 后输入完整地址。
- iPhone 真机没有 Release VM 会话，配置下述 Bonjour 后可自动发现并连接 HTTP 服务。未启用 Bonjour 时，Mac 安装 `brew install libusbmuxd` 后，选择 iPhone，点击“输入链接”，粘贴完整 HTTP 地址或整行 FlutterLookin 地址日志。客户端自动用 `iproxy` 转发实际端口。已手动转发时请选择“本机直连 · iOS / 已转发”。应用重启后需重新获取地址。
- 内测包看不到控制台日志时，可在 `await FlutterLookin.start(...)` 后读取 `FlutterLookin.sessionUri`，在内部调试菜单显示或复制。服务未开启或已关闭时返回 `null`。
- 可采集当前 Isolate 的 Widget 树、文字、布局、截图和图层预览。Release 不采集 Inspector 源码位置和调试属性。使用 `--obfuscate` 会影响类型名和按名称筛选根节点。Android 原生协调器仍仅限 Debug。

#### iOS Release Bonjour 自动连接

新增的 `_flutterlookin._tcp` HTTP 广播仅在 `kReleaseMode` 下启用。Debug 和 Profile 继续使用原有的 `_dartVmService._tcp` VM Service 发现和连接，不发布新的 HTTP 广播。原有手动 HTTP 入口仍可使用。

Release 应用必须调用 `FlutterLookin.start(enabled: true, screenshotKey: screenshotKey)` 启动 HTTP 服务，并使用上述全屏 `RepaintBoundary`。只配置 Info.plist 或只调用 `registerWith` 不会启动 HTTP 广播。

在宿主 `ios/Runner/Info.plist` 的顶层 `<dict>` 添加以下配置。已有 `NSBonjourServices` 时合并数组，保留原来的服务类型。

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>允许 FlutterLookin 发现并连接界面检查服务。</string>
<key>NSBonjourServices</key>
<array>
    <string>_flutterlookin._tcp</string>
</array>
```

更新依赖后执行 `flutter pub get` 并完整重新构建 iOS 应用，热重载无法安装新增原生插件。示例已配置这两项。首次使用允许 iPhone 和 Mac 的本地网络权限，拒绝后可在系统设置中重新开启。

iPhone 与 Mac 需要能通过本地网络发现 Bonjour 服务（通常连接同一 Wi-Fi），同时设备需要与 Mac 配对并信任。安装 `brew install libusbmuxd`，通过 USB 连接，或启用 Xcode 的网络设备连接。Mac 客户端刷新设备后会自动发现 HTTP 会话。只有一个 HTTP 会话时自动连接，多个会话时选择目标设备或应用，无需输入地址。

Release 模式下，库会广播实际 HTTP 端口和随机会话路径。Mac 验证服务身份后通过 `iproxy` 建立转发，HTTP 仍仅监听设备的 `127.0.0.1`。关闭服务时撤销广播，应用重启后广播新地址。Bonjour 广播含会话路径，因此仅在可信的内测网络启用。

仅插 USB 且无可用 Bonjour 网络时，无法依靠此广播自动发现，请使用上述手动 HTTP 链接。无需开放局域网 HTTP 监听端口。服务未启动、权限未允许、设备未配对、或 `iproxy` 未安装时，也无法自动连接。

#### 使用注意事项

- 本项目没有通过反射调用 Flutter 的下划线私有成员，也没有使用 Android 隐藏 API。它使用了 **公开但仅供调试或可能变化的接口**，包括 `debugVisitOnstageChildren`、`debugLayer`、`WidgetInspectorService`、VM Service Inspector 扩展，以及 Android Embedding 的 `FlutterJNI.getVMServiceUri()` / `isolateServiceId`。升级 Flutter 时要重新验证兼容性。
- 检查端口虽然只监听回环地址，并要求随机路径，ADB / `iproxy` 转发后本机其他进程仍可能访问；日志、快照和导出的 JSON 会暴露当前页面文字、诊断属性与源码路径。仅在可信设备和开发环境使用，不要分享会话地址或快照。
- 快照会遍历当前组件树、读取自定义诊断属性、截图并重绘部分图层，可能耗时、占用内存或触发有副作用的 `CustomPainter`。复杂页面应按需刷新，避免在敏感页面采集。
- Android 仅 Gradle 回退路径会对本机 VM Service 执行一段插件内固定的布局表达式；表达式不是由客户端传入。Mac 端会启动本机 `adb`、`xcrun` 和 `iproxy` 进程进行发现与端口转发。

## 变换和可见区域

0.4.5 的 Flutter 插件会记录每个节点的全局 Matrix4、局部尺寸、投影四角和裁剪轮廓。右侧 Transform 卡片显示全局矩阵及其平面分解，旋转和带符号的缩放是分解结果，可能与构造 Widget 时传入的参数不同。透视变换以矩阵和四角为准。更新后需要重新构建 Debug 宿主并采集新快照，旧快照中缺少的矩阵无法恢复。

Flutter 将单层内容投影到透明图集，Mac 叠加独立的 3D 观察视角。支持嵌套 Transform、RotatedBox、FittedBox、ClipRect、ClipRRect、ClipOval、ClipPath，以及 Opacity、FadeTransition、ColorFiltered、ImageFiltered 和 BackdropFilter。点选会反算到局部坐标并检查裁剪轮廓。测量普通矩形时显示轴向距离，遇到旋转、斜切、透视或异形裁剪时计算两条轮廓之间的最短距离，轮廓相交时为零。曲线用采样点近似，距离以 Flutter 逻辑像素表示。

![变换图层和轮廓测量](docs/contour.png)

背景滤镜使用先前采集到的 Flutter 绘制内容重放。多层背景滤镜叠加、原生纹理、自定义绘制顺序和超出布局范围的滤镜边缘可能有差异。隐藏部分子节点后会重新组合可见图层，已捕获的背景模糊不会随之重算。仅 Gradle 接入缺少独立纹理。

## 原生 Mac 操作

FlutterLookin 使用 SwiftUI 三栏界面和 AppKit / Core Animation 渲染器，直接请求 JSON 快照。使用四元数控制视角，3D 使用透视投影，2D 使用正交投影。可见 Widget 按重叠关系分配深度。三个 Scope 即使共享 RenderObject，也分别占三层。右键可逐个选择。

| 操作 | 用法 |
|---|---|
| 旋转 | 3D 默认正面显示，可用左键左右拖动或按左右方向键水平旋转。开启“自由旋转”后可上下拖动调整俯仰角、用触控板旋转调整滚转角。关闭后立即回到正面，保留缩放和平移 |
| 平移 | 空格 + 拖动、右键拖动、Shift + 左键拖动或触控板双指平移。2D 下也可直接左拖 |
| 缩放 | 鼠标滚轮、触控板捏合、⌘ + 双指滚动或底部滑块。⌘0 重置视角 |
| 点选 | 在预览中点击折叠组内的图片或文字，只展开到该组件的路径，其他分支保持收起。⌘ 单击和 ⌘ 双击同样可按命中路径展开。双击组件行或点左侧箭头可直接切换整个分支。重复点击已展开的图层可轮换重叠层，右键列出指针下的组件 |
| 聚焦 | 右键选择聚焦子树，按 Esc 或点击“退出聚焦”恢复。双击默认展开或折叠，可在设置中改为聚焦 |
| 测量 | 先选基准组件，点击“测量”或按住 ⌥，悬停预览，点击固定，Esc 退出。主画布保持视角、缩放和平移，右侧独立显示测量图和 Flutter 逻辑像素数值。包含关系显示四边距 |
| 组件树 | 拖动两侧分隔条调整宽度，双击复位。支持水平和垂直滚动。⌘F 搜索，回车定位。方向键上下选择、左右折叠和展开。用树上的箭头首次展开显示整棵子树，重新展开保留之前手动折叠的分支。右键「递归展开」可打开所有后代 |
| 管理子树 | 左侧右键菜单可展开、折叠、隐藏、导出 PNG 或复制诊断数据。顶部预览选项可关闭截图查看线框 |
| 快照 | ⌘R 刷新，⌘S 保存 JSON，⌘O 离线打开。快照包含截图和源码路径，请勿公开分享 |

刷新设备列表会保留当前快照、选择和测量点。采集临时失败时，状态栏显示上一帧的采集时间，可点「重试」再次采集。设备明确报告 Flutter 页面已离开前台时清空预览。测量部分重叠的矩形时，可同时查看对应边缘的偏差，交换基准组件后读数一致。

右键有源码位置的树节点，选「在编辑器打开」可跳到 VS Code 对应行列，未安装 VS Code 时尝试用 Xcode 打开对应行。来自其他机器的快照会在路径失效时提示选择本地 Flutter 工程目录，同一快照内可复用该目录。

右侧 Widget 页中的“显示 Widget 子树”只改变预览可见性，保留左侧树。勾选隐藏分支中的节点会连同祖先恢复显示。实时布局刷新会重新读取快照。切换到 Render 或 Debug 可查看布局属性和原始诊断数据。

![测量文字与按钮四边的距离](docs/measure.png)

3D 展开时，每个组件只绘制自己的内容。选中时按组件轮廓叠加半透明蓝色填充和描边，重叠的 Image 保留在自己的深度。显式声明的 DecorationImage 使用装饰画笔绘制。Image 和 RawImage 只使用独立图片纹理。缺少纹理时，3D 视图保留边框，右侧提示重新采集。右侧预览与「导出节点 PNG」显示当前节点自己的绘制内容。折叠组、右键菜单中的「导出子树 PNG」和测量图按子树合成，跳过隐藏分支，并在当前快照内缓存。2D 完整预览仍使用原始合成图。

更新插件后请重新构建 Debug 宿主，以获取 Element 标识、独立纹理、属性分组和 Android 原生遮挡蒙版。整页刷新时优先按 Element 恢复选择、隐藏和折叠状态。旧快照缺少独立纹理时，未声明背景的装饰保留透明，纯色底文字尝试估算字形。采集时按图层尺寸预排图集，空间不足时优先降低大图的预览分辨率。复杂裁剪、混合模式、前景装饰及原生纹理可能存在偏差。采集会再次调用 CustomPainter.paint，请保持绘制函数无副作用。

## 导航栈和设置

在 Flutter 初始化时设置导航根组件名称。每个引擎独立配置。

```dart
FlutterLookin.flutterRootNodeWidgetName = 'NavigatorExt';
```

Android 宿主也可以配置 Kotlin 入口。

```kotlin
dev.flutterlookin.FlutterLookinPlugin.flutterRootNodeWidgetName = "NavigatorExt"
```

采集从匹配组件最上方的在场子节点开始，未匹配时保留原树。设置为 null 取消。Mac 设置中的“导航根组件”可在客户端聚焦已采集的分支。筛选组件树不会裁掉整屏截图中的其他内容。

点击齿轮或按 ⌘, 打开设置。外观、颜色格式、图层选中对比度、双击动作和非 UI 组件过滤保存在本机。统计默认关闭，启用后只在本机计数，需手动分享。VM 中转支持通过 Bonjour 自动发现 iOS 模拟器和真机的 Flutter Debug 会话，在顶部设备列表选择即可连接。也可选择本机直连，输入完整的 `ws://127.0.0.1:端口/会话路径/ws`，会自动启用 VM 中转。需要 Debug 应用注册 `ext.flutterlookin.snapshot`。此路径读取 Dart 快照，不提供原生遮挡信息，真机自动创建并在断开时关闭 iproxy 隧道。

“Release 下合并共用 RenderObject 的图层”默认开启：共用同一个 RenderObject 的 Widget 在画布上只显示一层，组件树仍保留所有 Widget；关闭后每个 Widget 单独一层。设置保存在本机，切换立即生效，仅适用于标记为 Release 的快照。Debug、Profile 和未包含构建模式的旧快照保持每个 Widget 一层；已有 Release 应用需要更新 FlutterLookin 并重新构建，以传出构建模式。

## iOS 接入

iOS 使用纯 Dart 采集。无需添加 CocoaPods 版 FlutterLookinServer。Kotlin 服务依赖 Android Embedding，仅适用于 Android。

1. 在 Flutter 应用添加本地依赖并在 `runApp()` 后调用 `FlutterLookin.registerWith()` 或 `FlutterLookin.start()`。本项目的 example/lib/main.dart 已配置好，可执行 `flutter run --debug -d 模拟器编号`。
2. 在 Mac 客户端顶部的设备列表选择 `iOS · 模拟器 · 应用标识`，自动读取端口和会话认证路径，无需手动输入。保持 Flutter Debug 应用在前台；多个会话会分别列出。若没有发现，点击刷新，或选择“本机直连 · iOS / 已转发”粘贴 Flutter 日志中的完整 FlutterLookin HTTP / 本机 VM WebSocket 链接。模拟器与 Mac 共享回环网络，无需 ADB。
3. iOS 真机连接并信任 Mac 后，刷新设备列表，可看到设备名及 USB / 网络连接方式。前台运行已接入本插件的 Flutter Debug 应用并允许本地网络，选择设备或其具体调试会话即可自动转发连接。Mac 需要 Xcode 和 `brew install libusbmuxd`；客户端按设备 UDID 启动 iproxy，分配本机临时端口，断开时关闭。没有发现会话时检查应用的 `_dartVmService._tcp` Bonjour 声明及本地网络授权；设备可见不代表 Debug 服务已启动。手动 HTTP 连接仍需自行运行 `iproxy 本机端口:设备端口`；设备端口以 Flutter 日志中的实际地址为准，不能假定总是 47175。

iOS 模拟器和 USB 真机已验证 FlutterBoost 宿主的自动发现、VM 连接和快照采集。同名应用按 Bonjour 接口区分，客户端只展示通过 VM 检查的会话。即使宿主未转发 resumed 通知，页面仍可在绘制新帧后采集。切到后台或暂停绘制时请先恢复页面再刷新。纯 Dart 模式只看当前 Isolate 的第一个 RenderView。若没有源码创建信息，左侧使用“精简层级”过滤包装节点，可取消勾选查看完整树。iOS 不具备 Android 原生协调器的多引擎发现、原生遮挡检测和 PlatformView 合成。

## Android 运行示例

真机请先开启开发者选项和 USB 调试，用数据线连接 Mac，在手机上允许调试。点击客户端左上角刷新，在列表中按型号和序列号选择 Android 设备。已通过 ADB 连接的无线设备也可选择。待授权或离线的设备会显示状态，处理后再次刷新。选择已就绪的设备后，客户端自动读取 FlutterLookin 日志并转发端口，无需输入地址。

连接已授权 USB 调试的 Android 设备或启动模拟器。在仓库根目录执行以下命令。

```sh
cd example
flutter pub get
flutter run --debug
```

默认示例同时启动两个服务。若只需原生入口，使用 `flutter run --debug -t lib/native.dart`。此入口无需调用 `FlutterLookin.start()`。

打开 FlutterLookin。只有一台设备时自动连接，多台设备时选择目标后点击“连接”。客户端从对应的日志标签读取回环会话地址，分配临时 ADB 转发，退出时移除。默认端口被其他应用占用时，Android 原生与 Dart 服务都会自动分配临时端口；Mac 客户端的 ADB 转发也使用系统分配的本机端口。客户端优先按前台应用进程读取日志。日志已过期或无法自动识别端口时，点击“输入链接”，粘贴包含随机路径和末尾斜杠的完整地址。热重启后 Dart 地址可能变化，需要重新连接。

如需使用保留的旧浏览器面板（不含原生 3D 交互），先从 `adb logcat -s FlutterLookin:I` 读取原生服务的实际端口，再执行 `adb forward tcp:本机端口 tcp:设备端口` 并打开日志中的会话地址；若两端端口不同，需将地址中的端口改为本机端口。Dart 服务地址在 `flutter:I` 日志中。使用完执行 `adb forward --remove tcp:本机端口`，多设备时加 `-s 设备编号`。默认原生端口为 47176、Dart 端口为 47175，占用时会自动更换。

## 接入现有 Flutter 工程或混合模块

先按上方“快速接入”添加 `FlutterLookin` 依赖，按需启用 Dart HTTP 入口。以下为 Android 宿主配置和采集机制。

使用 Android Embedding v2，示例环境为 Flutter 3.38.6、compileSdk 36、minSdk 24、JDK 17 及以上。Android 工程应启用 Kotlin 和 Android Library 插件，可参考 example/android/settings.gradle.kts。对自行关闭插件自动注册的 Engine，要确保宿主调用标准 GeneratedPluginRegistrant。已由 Flutter 加载插件的项目无需重复添加 Gradle 依赖。

**原生入口**随 Debug Manifest 中的非导出 ContentProvider 启动。Kotlin 在采集时从获得焦点的 Activity 查找可见 FlutterView，再读取对应 FlutterEngine 和 Isolate，使用 WebSocket 调用 VM Service 的 ext.flutterlookin.layout。Flutter 自动注册扩展，通过 WidgetInspectorService、Element 和 RenderObject 采集布局。若调试器独占 VM 连接则使用同一引擎的 MethodChannel。截图来自 FlutterRenderer 与合成层。Release 不包含 Android 原生服务、Provider 或原生面板资源。显式开启的 Dart HTTP 服务自带网页面板。

**Dart HTTP 入口**的初始化代码见上方“快速接入 → 2B”。

同一进程只需在一个长期存活的 Engine 启动 Dart HTTP 服务，即可通过原生协调器切换当前可见引擎。这个 Engine 销毁后其 HTTP 服务也会关闭。原生 47176 入口独立于该 Engine。可用 `FlutterLookin.start(port: 47177)` 自定义 Dart 端口，`await FlutterLookin.stop()` 仅关闭当前 Dart 服务。

要保留完全由 Dart 采集的旧行为，可使用 `FlutterLookin.start(dartOnly: true)`。此模式只采集当前 Isolate 的第一个 RenderView，不提供跨引擎切换、原生遮挡检测和原生合成能力。未注册原生插件时 Dart 入口也会回退到这一模式。

**仅用 Gradle 的备选方式**适用于不修改 Flutter 依赖的已有 Android 宿主。将本仓库 android 目录作为独立子工程，保留相邻的 lib 目录用于生成面板。需在 local.properties 设置 flutter.sdk 或 gradle.properties 设置 flutterlookin.flutterSdk。此方案依赖 VM 允许直接连接，能力受限，优先使用上面的插件方式。

```kotlin
// settings.gradle.kts
include(":flutterlookin-server")
project(":flutterlookin-server").projectDir = file("../FlutterLookin/android")

// app/build.gradle.kts
dependencies {
    debugImplementation(project(":flutterlookin-server"))
}
```

只用 Gradle 时读取标准 Inspector 的 getRootWidgetTree，并尝试固定的 VM 布局表达式。没有表达式编译服务时只能看树和截图，可能包含保留路由。调试器独占 VM 时需添加 Flutter 插件。已在独立 Debug APK 验证只接 Gradle 的回退路径，可以读取 279 个节点和截图，无法精确点选。

## 混合场景

- **缓存复用与多引擎**。刷新时重新匹配当前已挂载的可见 Engine，同屏多个引擎通过顶部下拉框切换。每个入口共用一个端口。不会枚举后台缓存中的全部 Engine。
- **FlutterBoost**。通过 debugVisitOnstageChildren 跳过保留在 Overlay 中的非活动容器，同时跳过未绘制的子节点。透明路由可能同时显示上下层。过渡动画完成后再刷新。
- **原生遮挡**。失焦、切换到纯原生 Activity 或被同窗口不透明兄弟 View 完全覆盖时，刷新会清空旧画面。部分遮挡使用矩形蒙版。特殊绘制顺序、半透明窗口、旋转或异形裁剪可能产生偏差。
- **PlatformView**。保留 Flutter 的 AndroidView 等组件和可采集的原生像素。已验证普通 TextView。独立 SurfaceView、视频、地图、受保护内容和仅支持硬件 Canvas 的视图可能缺图。不会展开原生子树。
- **预览**。默认只看项目组件。重复点击可轮换重叠区域，底部路径可回到祖先。Mac 应用在本地隐藏子树和选取区域，设备界面保持原状。快照按需刷新，布局与截图可能在动画中有一帧偏差。

服务仅用于可信的本地调试和内测环境。会话地址可读取界面、文字、诊断值和源码路径，请勿分享日志。FlutterLookin 不加载网页，也不需要原 iOS FlutterLookin Mac 协议。

## 构建和验证

```sh
flutter pub get
sh tool/check.sh
sh macos/check.sh
bash macos/build.sh
# 可选，传入本地 FlutterBoost 5.0.2 源码路径
sh tool/boost_check.sh /path/to/flutter_boost
```

可运行 `flutter test --no-pub --dart-define=FLUTTERLOOKIN_TRANSFORM_FIXTURE=/tmp/pv-transform.json test/transform_test.dart` 生成变换场景，作为 `macos/test.sh` 的第三个参数。

可运行 `flutter test --no-pub --dart-define=FLUTTERLOOKIN_TAB_FIXTURE=/tmp/pv-tabs.json test/tab_layers_test.dart` 生成 RTL 标签栏快照，作为下方脚本的第二个参数。

Mac 交互回归测试使用 `example/lib/layers.dart` 页面，在客户端按 ⌘S 保存快照后运行 `bash macos/test.sh /path/to/FlutterLookin.json`。测试涵盖共享 RenderObject 的独立深度、文字透明度、测量视角稳定性、深树滚动、分栏拖动、间距、隐藏和聚焦恢复。

混合自动化需先在 Pixel 3a API 34 模拟器（1080 × 2220）运行示例。脚本会打开 Debug 示例的双引擎 Activity，点击缓存与遮挡按钮。

```sh
export ANDROID_SERIAL=emulator-5584  # 改成测试模拟器编号
python3 tool/hybrid_check.py
```

脚本从当前应用日志读取原生服务的实际端口，自动分配并清理本机 ADB 转发端口。

执行 `bash tool/gradle_only_check.sh` 可在 build 目录单独构建一个仅依赖 Gradle 的验证宿主，需要先为 example 生成 android/local.properties。
