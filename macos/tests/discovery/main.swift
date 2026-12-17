import Cocoa

setbuf(stdout, nil)

func deviceList(_ entries: [[String: Any]]) -> Data {
  try! PropertyListSerialization.data(fromPropertyList: ["DeviceList": entries], format: .xml, options: 0)
}
func muxDevice(_ serial: String, _ transport: String, name: String? = nil) -> [String: Any] {
  var properties: [String: Any] = ["SerialNumber": serial, "ConnectionType": transport]
  properties["DeviceName"] = name
  return ["Properties": properties]
}
let muxEntries = [
  muxDevice("phone-a", "Network"), muxDevice("phone-a", "USB", name: "测试 iPhone"),
  muxDevice("phone-a", "Network"), muxDevice("phone-b", "Network"),
  muxDevice("", "USB"), muxDevice("unknown", "Other"), ["DeviceID": 9],
]
for entries in [muxEntries, Array(muxEntries.reversed())] {
  let phones = IOSDevice.parseDevices(deviceList(entries))
  precondition(phones.count == 2)
  precondition(phones[0].udid == "phone-a" && !phones[0].network && phones[0].name == "测试 iPhone")
  precondition(phones[1].udid == "phone-b" && phones[1].network && phones[1].name == "iOS 设备")
}
precondition(IOSDevice.parseDevices(Data("invalid".utf8)).isEmpty)
precondition(IOSDevice.parseDevices(deviceList([])).isEmpty)
print("PASS: usbmuxd device enumeration, USB preference, unnamed devices and invalid responses")

precondition(IOSDevice.lockdownString(from: ["Value": "张杰的 iPhone"]) == "张杰的 iPhone")
precondition(IOSDevice.lockdownString(from: ["Value": "  "]) == nil)
precondition(IOSDevice.lockdownString(from: ["Error": "PasswordProtected", "Value": "stale"]) == nil)
precondition(IOSDevice.lockdownString(from: ["Value": 42]) == nil)

// These selections previously reached ADB.addresses and hung in logcat.
let staleModel = Inspector()
for selection in ["iOS · iPhone · USB · FB001C", "removed-android-serial", ""] {
  staleModel.device = selection
  staleModel.connect()
  precondition(!staleModel.loading && staleModel.status.contains("信息已失效"))
}
print("PASS: stale iOS and unknown selections cannot enter ADB connection flow")

precondition(IOSDiscovery.appName(from: "SawaPlay · 1234") == "SawaPlay")
precondition(IOSDiscovery.appName(from: "SawaPlay · 1234 (2)") == "SawaPlay")
precondition(IOSDiscovery.appName(from: "Release discovery test") == "Release discovery test")

let duplicatePhoneA = IOSDevice(name: "iPhone", udid: "phone-a", network: false, productVersion: "27.2.1")
let duplicatePhoneB = IOSDevice(name: "iPhone", udid: "phone-b", network: false, productVersion: "27.2.1")
precondition(duplicatePhoneA.label == duplicatePhoneB.label && duplicatePhoneA.id != duplicatePhoneB.id)
precondition(Dictionary(uniqueKeysWithValues: [duplicatePhoneA, duplicatePhoneB].map { ($0.id, $0) }).count == 2)

let invalidResolver = IOSDiscovery()
var discoveryError = ""
invalidResolver.diagnostic = { discoveryError = $0 }
invalidResolver.resolveService(named: String(repeating: "x", count: 64))
precondition(discoveryError.contains("服务实例名无效"))
print("PASS: discovery errors reach diagnostics")

if let flag = CommandLine.arguments.firstIndex(of: "--mux-fixture") {
  let phones = IOSDevice.devices(socketPath: CommandLine.arguments[flag + 1])
  precondition(phones.count == 1 && phones[0].name == "测试手机" && !phones[0].network)
  precondition(phones[0].productType == "iPhone15,2" && phones[0].productVersion == "18.5")
  precondition(phones[0].label == "测试手机 · iOS 18.5 · USB")
  print("PASS: native lockdownd name, ProductType, ProductVersion and device label")
}

if let flag = CommandLine.arguments.firstIndex(of: "--mux-no-name-fixture") {
  let phones = IOSDevice.devices(socketPath: CommandLine.arguments[flag + 1])
  precondition(phones.count == 1 && phones[0].productType == "iPhone15,2" && phones[0].productVersion == "18.5")
  precondition(phones[0].label.contains("iOS 18.5") && !phones[0].label.contains("iPhone15,2"))
  print("PASS: ProductType and ProductVersion remain available when DeviceName fails")
}

let dartLog = "I/flutter : FlutterLookin • http://127.0.0.1:47175/session/"
let combined = """
  I/FlutterLookin: http://127.0.0.1:47176/old/
  I/FlutterLookin: http://127.0.0.1:35001/current/
  I/flutter : FlutterLookin • http://127.0.0.1:35002/earlier/
  \(dartLog)
  I/flutter : http://127.0.0.1:9100/other/
  """
precondition(ADB.candidates(combined, scoped: true).map(\.port) == [47175])
precondition(ADB.candidates(dartLog, scoped: true).first?.port == 47175)
let dynamicPort = "I/flutter : FlutterLookin • http://127.0.0.1:35002/session/"
precondition(ADB.candidates(dynamicPort, scoped: true).first?.port == 35002)
precondition(ADB.candidates(dynamicPort, scoped: false).isEmpty)

let releaseURL = "http://127.0.0.1:51234/Ab_cd-9/"
for input in [releaseURL, "flutter: FlutterLookin • " + releaseURL] {
  let parsed = try ADB.parseAddress(input)
  precondition(parsed.absoluteString == releaseURL)
}
for bad in ["http://127.0.0.1:0/path/", "http://127.0.0.1:47175/", releaseURL + "snapshot", "http://example.com:47175/path/"] {
  precondition((try? ADB.parseAddress(bad)) == nil)
}
print("PASS: iOS Release HTTP address and console log")

let usb = AndroidDevice("AB123 device usb:1-2 product:foo model:Pixel_8 transport_id:3")!
precondition(usb.serial == "AB123" && usb.label.contains("Pixel 8") && usb.label.contains("USB"))
precondition(usb.instruction == nil)
precondition(AndroidDevice("AB124 unauthorized usb:2-1")?.instruction != nil)
precondition(AndroidDevice("AB125 offline")?.instruction != nil)
precondition(AndroidDevice("emulator-5554 device")!.label.contains("模拟器"))
precondition(AndroidDevice("192.168.1.2:5555 device")!.label.contains("无线"))
precondition(AndroidDevice("List of devices attached") == nil)
print("PASS: Android USB, wireless, emulator and authorization states")

var androidLabel = usb
androidLabel.systemVersion = "15"
precondition(androidLabel.label == "Pixel 8 · Android 15 · USB")
precondition(!androidLabel.label.contains(androidLabel.serial))
precondition(IOSDevice(name: "iPhone", udid: "hidden-id", network: true, productVersion: "27.2.1").label == "iPhone · iOS 27.2.1 · 无线")
precondition(ADB.property("ro.build.version.release", in: "[ro.build.version.release]: [15]\n[other]: [1]") == "15")
precondition(ADB.property("missing", in: "[ro.build.version.release]: [15]") == nil)
precondition(ADB.processPackage(pid: 123, in: "PID NAME\n123 com.example.app:worker\n124 com.other.app") == "com.example.app")
precondition(ADB.processPackage(pid: 999, in: "123 com.example.app") == nil)
precondition(ADB.applicationLabel(in: "package: name='com.example.app'\napplication-label:'示例应用'\n") == "示例应用")
print("PASS: unified Android/iOS labels, system version, serving package and app label")

func txt(_ code: String) -> Data {
  NetService.data(fromTXTRecord: ["authCode": Data(code.utf8)])
}
let expected = "ws://127.0.0.1:12345/Ab_-9=/ws"
for code in ["Ab_-9=", "Ab_-9=/"] {
  precondition(
    IOSDiscovery.endpoint(port: 12345, txt: txt(code))?.absoluteString
      == expected)
}
precondition(IOSDiscovery.endpoint(port: 0, txt: txt("abc=")) == nil)
precondition(IOSDiscovery.endpoint(port: 12345, txt: Data([45, 0])) == nil)
for code in ["", "../test", "abc?bad"] {
  precondition(IOSDiscovery.endpoint(port: 12345, txt: txt(code)) == nil)
}
print("PASS: Bonjour authentication path, local addresses and invalid records")

if CommandLine.arguments.contains("--devices") {
  print("Connected iOS devices (usbmuxd):", IOSDevice.devices().map { $0.label })
}

if CommandLine.arguments.contains("--paired") {
  let discovery = IOSDiscovery()
  discovery.physicalDevices = IOSDevice.devices()
  var labels = [String]()
  discovery.changed = { labels = $0.keys.sorted() }
  discovery.start()
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 5))
  print("Visible sessions:", labels)
  precondition(labels.count == 2 && labels.filter { $0.contains("模拟器") }.count == 1)
  discovery.stop()
}

if CommandLine.arguments.contains("--live") {
  let discovery = IOSDiscovery()
  discovery.physicalDevices = IOSDevice.devices()
  print("Connected iOS devices:", discovery.physicalDevices.map { $0.label })
  var attempted = Set<String>()
  var passed = false
  discovery.changed = { endpoints in
    for (name, session) in endpoints where attempted.insert(session.url.absoluteString).inserted {
      if CommandLine.arguments.contains("--phone") != (session.device != nil) { continue }
      print("Discovered:", name)
      Task { @MainActor in
        do {
          let tunnel = try IOSForward(session)
          defer { withExtendedLifetime(tunnel) {} }
          let snapshot = try await vmSnapshot(tunnel.url, engine: "")
          precondition(!snapshot.nodes.isEmpty)
          print("PASS: discovered iOS VM snapshot with", snapshot.nodes.count, "nodes")
          passed = true
        } catch { print("Session unavailable:", name, error.localizedDescription) }
      }
    }
  }
  discovery.start()
  let deadline = Date(timeIntervalSinceNow: 20)
  while !passed && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
  if !passed {
    print("No usable iOS FlutterLookin session discovered")
    exit(1)
  }
  withExtendedLifetime(discovery) {}
}

let httpTXT = NetService.data(fromTXTRecord: ["path": Data("/release_test/".utf8)])
precondition(IOSDiscovery.httpEndpoint(port: 47175, txt: httpTXT)?.absoluteString == "http://127.0.0.1:47175/release_test/")
precondition(IOSDiscovery.httpEndpoint(port: 0, txt: httpTXT) == nil)
precondition(IOSDiscovery.httpEndpoint(port: 47175, txt: NetService.data(fromTXTRecord: ["path": Data("/../".utf8)])) == nil)

if let flag = CommandLine.arguments.firstIndex(of: "--http-fixture") {
  let port = Int(CommandLine.arguments[flag + 1])!
  let service = NetService(domain: "local.", type: "_flutterlookin._tcp.", name: "Release discovery test", port: Int32(port))
  service.setTXTRecord(httpTXT)
  let discovery = IOSDiscovery()
  _ = NSApplication.shared
  let model = Inspector()
  let resolver = IOSDiscovery()
  var resolvedDirectly = false
  resolver.changed = { endpoints in
    resolvedDirectly = endpoints.values.contains { $0.url.port == port }
  }
  var passed = false
  discovery.changed = { endpoints in
    guard !passed, let session = endpoints.values.first(where: { $0.url.port == port }) else { return }
    precondition(session.url.scheme == "http" && session.url.path == "/release_test")
    precondition(session.appName == "Release discovery test")
    passed = true
  }
  discovery.start()
  model.device = direct
  model.scan()
  service.publish()
  resolver.resolveService(named: "Release discovery test")
  let deadline = Date(timeIntervalSinceNow: 12)
  while (model.snapshot == nil || !resolvedDirectly) && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
  precondition(model.snapshot != nil, "Automatic HTTP capture failed: \(model.status)")
  precondition(model.connectedIOSAppName == "Release discovery test", "Unexpected app: \(model.connectedIOSAppName ?? "nil"), device: \(model.device)")
  precondition(model.deviceLabel(model.device).contains("Release discovery test"))
  model.disconnect()
  precondition(model.connectedIOSAppName == nil)
  discovery.stop()
  resolver.stop()
  service.stop()
  precondition(resolvedDirectly, "Direct Resolve without Browse failed")
  precondition(passed, "HTTP Bonjour discovery and authenticated verification failed")
  print("PASS: live HTTP Bonjour publication, resolution and authenticated verification")
}

if CommandLine.arguments.contains("--android-http-fixture") {
  let model = Inspector()
  model.scan()
  let deadline = Date(timeIntervalSinceNow: 15)
  while (model.snapshot == nil || model.connectedAndroidAppName == nil) && Date() < deadline {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
  }
  precondition(model.snapshot != nil, "Android fixture capture failed: \(model.status)")
  precondition(model.connectedAndroidAppName == "测试 App", "App name did not resolve from the serving process")
  precondition(model.deviceLabel(model.device) == "测试 App · 测试 Android · Android 15 · USB")
  model.disconnect()
  precondition(model.connectedAndroidAppName == nil)
  print("PASS: Android device metadata, serving App label, unified display and disconnect cleanup")
}
