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
    GeneratedPluginRegistrant.register(with: self)
#if FLUTTERLOOKIN_BONJOUR
    if let registrar = self.registrar(forPlugin: "FlutterLookinPlugin") {
      FlutterLookinPlugin.register(with: registrar)
    }
#endif
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
