# iOS Release Bonjour 自动发现（可选）

[返回接入说明](../README.md)

`pubspec.yaml` 不声明 iOS 原生插件。iOS Debug / Profile 使用 Dart 的 VM Service 扩展，无需安装原生 pod。Release 如需自动发现 HTTP 会话，接入方需自行安装根目录的 `FlutterLookin.podspec`，并把 `FlutterLookinPlugin` 注册到运行 Dart 入口的 Engine。这个 Objective-C 类只发布 Bonjour；组件树、截图和 HTTP 服务仍由 Flutter 模块中的 Dart 代码提供。Release 仅使用手动 HTTP 链接时，也可以不接入原生 pod。

## 普通 Flutter 应用

先按 [README](../README.md) 加入 Flutter 依赖并启动 Release HTTP 服务。在应用的 `ios/Podfile` 中，于 Runner target 内的 `flutter_install_all_ios_pods` 后添加：

```ruby
target 'Runner' do
  flutter_install_all_ios_pods File.dirname(File.realpath(__FILE__))
  pod 'FlutterLookin', :path => '../../FlutterLookin', :configurations => ['Release']
end
```

这里的 `:path` 指向含根目录 `FlutterLookin.podspec` 的仓库，按实际目录调整。也可以用下面的 Git 方式安装。若内测构建使用自定义 Xcode 配置，把相应配置名加入 `:configurations`。

在 Runner target 的 **Release** Build Settings 中，将 `FLUTTERLOOKIN_BONJOUR` 加到 `SWIFT_ACTIVE_COMPILATION_CONDITIONS`（保留 `$(inherited)`）。在现有 AppDelegate 的插件注册流程后手动注册：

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
    GeneratedPluginRegistrant.register(with: self) // 保留项目原有的注册调用
#if FLUTTERLOOKIN_BONJOUR
    if let registrar = self.registrar(forPlugin: "FlutterLookinPlugin") {
      FlutterLookinPlugin.register(with: registrar)
    }
#endif
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
```

`GeneratedPluginRegistrant` 不再包含 iOS FlutterLookin；不要修改生成文件。已有 AppDelegate 时只加入条件导入和手动注册代码，不要重复调用 `GeneratedPluginRegistrant.register`。执行 `flutter pub get`，进入 `ios` 运行 `pod install`（使用 Bundler 的项目执行 `bundle exec pod install`），然后完整重建 Release 包。Bonjour 所需的 Info.plist 和 Dart 初始化见下方“配置发现权限并连接”。

## 原生 iOS 应用嵌入 Flutter 模块（add-to-app）

Flutter 模块照常添加 Dart 依赖并执行 `flutter pub get`。宿主保留现有的 Flutter podhelper 接入，在应用 target 内另外声明原生 pod；`install_all_flutter_pods` 不会安装 FlutterLookin：

```ruby
flutter_application_path = '../my_flutter'
load File.join(flutter_application_path, '.ios', 'Flutter', 'podhelper.rb')

target 'MyNativeApp' do
  install_all_flutter_pods(flutter_application_path)
  pod 'FlutterLookin', :path => '../FlutterLookin', :configurations => ['Release']
end

post_install do |installer|
  flutter_post_install(installer) if defined?(flutter_post_install)
end
```

路径以原生宿主目录为基准。执行 `pod install` 后完整构建宿主，并在宿主应用 target 实际使用的 Info.plist 中添加下方 Bonjour 配置。对于自行创建 FlutterEngine 的宿主，在运行 Flutter 页面的 **同一个 Engine** 上手动注册；多 Engine 时分别注册需要启动服务的 Engine：

```swift
import Flutter
import FlutterPluginRegistrant
#if FLUTTERLOOKIN_BONJOUR
import FlutterLookin
#endif

flutterEngine.run()
GeneratedPluginRegistrant.register(with: flutterEngine) // 保留项目原有流程
#if FLUTTERLOOKIN_BONJOUR
if !flutterEngine.hasPlugin("FlutterLookinPlugin"),
   let registrar = flutterEngine.registrar(forPlugin: "FlutterLookinPlugin") {
  FlutterLookinPlugin.register(with: registrar)
}
#endif
```

同样只在安装此 pod 的宿主构建配置中定义 `FLUTTERLOOKIN_BONJOUR`。FlutterBoost 等集成层若已注册其他插件，沿用其流程并单独注册 FlutterLookin。若宿主使用预编译 XCFramework，Flutter 模块仍需包含 Dart 依赖；原生宿主按上述方式另行安装和注册此 pod，更新对应模式的 Flutter 框架产物。生成的 iOS 插件注册代码不会包含 FlutterLookin。

## 通过 Git 安装原生 pod

本地 `:path` 也可替换为：

```ruby
pod 'FlutterLookin',
    :git => 'https://github.com/zhangjie579/FlutterLookin',
    :commit => '<包含根目录 FlutterLookin.podspec 的提交 SHA>',
    :configurations => ['Release']
```

Git 依赖使用仓库根目录的 podspec。自定义内测配置可替换或扩充 `['Release']`，并为相同配置设置 Swift 编译条件。Dart 侧仍需调用 `FlutterLookin.start(enabled: true, screenshotKey: screenshotKey)`；原生 pod 本身不启动 HTTP 服务。

## 确认安装是否生效

- 手动接入 Bonjour 的宿主 `Podfile.lock` 应出现 `FlutterLookin`；生成的插件注册文件不应再包含 iOS `FlutterLookinPlugin`。
- Release 启动后若日志出现 `MissingPluginException`，检查原生 pod 是否安装到当前配置，以及是否注册到了实际运行 Dart 的 Engine。HTTP 服务仍可手动连接。
- 若日志提示缺少 `NSBonjourServices` 或 `NSLocalNetworkUsageDescription`，检查实际宿主 target 的 Info.plist。

## 配置发现权限并连接

新增的 `_flutterlookin._tcp` HTTP 广播仅在 `kReleaseMode` 下启用。Debug 和 Profile 继续使用原有的 `_dartVmService._tcp` VM Service 发现和连接，不发布新的 HTTP 广播。原有手动 HTTP 入口仍可使用。

Release 应用必须调用 `FlutterLookin.start(enabled: true, screenshotKey: screenshotKey)` 启动 HTTP 服务，并使用 [README 通用 Dart 代码](../README.md#dart-接入两端所有模式共用) 中的全屏 `RepaintBoundary`。只配置 Info.plist 或只调用 `registerWith` 不会启动 HTTP 广播。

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

iPhone 与 Mac 需要能通过本地网络发现 Bonjour 服务（通常连接同一 Wi-Fi），同时设备需要与 Mac 配对并信任。安装 `brew install libusbmuxd`，通过 USB 连接；也可使用已配对且能被系统 `usbmuxd` 列出的网络设备。设备列表直接读取 macOS 自带的 `usbmuxd`，连接流程无需安装 Xcode。Mac 客户端刷新设备后会自动发现 HTTP 会话。只有一个 HTTP 会话时自动连接，多个会话时选择目标设备或应用，无需输入地址。

Release 模式下，库会广播实际 HTTP 端口和随机会话路径。Mac 验证服务身份后通过 `iproxy` 建立转发，HTTP 仍仅监听设备的 `127.0.0.1`。关闭服务时撤销广播，应用重启后广播新地址。Bonjour 广播含会话路径，因此仅在可信的内测网络启用。

仅插 USB 且无可用 Bonjour 网络时，无法依靠此广播自动发现，请使用上述手动 HTTP 链接。无需开放局域网 HTTP 监听端口。服务未启动、权限未允许、设备未配对、或 `iproxy` 未安装时，也无法自动连接。


## 自动连接排查

Mac 通过系统 `usbmuxd` 枚举设备，并直接连接手机的 `lockdownd` 读取 `DeviceName`、`ProductType` 和 `ProductVersion`，设备列表显示名称和 iOS 版本，隐藏 `ProductType` 机型标识和 UDID，无需 Xcode、`devicectl` 或 `ideviceinfo`。这些设备信息缓存在本机，读取失败时用于显示；设备是否在线始终由当前连接列表决定。设备信息失效时，客户端要求刷新设备列表，不会将 iOS 标签作为 ADB 序列号。

客户端会保存近期验证成功的 Bonjour 实例名，刷新时同时尝试直接 `DNSServiceResolve`，作为 Browse 未枚举服务时的备用路径。也可选择 iPhone 后在“输入链接”中输入完整 Release 服务实例名（例如 `SawaPlay · 1234`，以实际广播为准）。实例名包含进程号，应用重启后可能改变；旧名称无法发现新进程，需重新获取名称或输入完整 HTTP 地址。

状态栏与系统日志保留 Bonjour 浏览、解析、端口转发和服务验证阶段的错误。广播存在不代表 HTTP 仍可访问；若验证提示端口不可达，请确认手机应用仍在前台且 HTTP 服务正常运行，再刷新连接。仅凭广播和连接被拒绝无法确定移动端服务生命周期的具体故障原因。

自动发现并验证成功的会话会在设备列表显示 Bonjour 广播中的 App 名称；只有一个会话的手机条目也会显示该名称。未经过 Bonjour 发现的手动 HTTP 连接暂不提供 App 名称。
