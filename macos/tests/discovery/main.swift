import Cocoa

setbuf(stdout, nil)

let dartLog = "I/flutter : PickView • http://127.0.0.1:47175/session/"
let combined = """
  I/PickView: http://127.0.0.1:47176/old/
  I/PickView: http://127.0.0.1:35001/current/
  \(dartLog)
  I/flutter : http://127.0.0.1:9100/other/
  """
precondition(ADB.candidates(combined, scoped: true).map(\.port) == [35001, 47175])
precondition(ADB.candidates(dartLog, scoped: true).first?.port == 47175)

let releaseURL = "http://127.0.0.1:51234/Ab_cd-9/"
for input in [releaseURL, "flutter: PickView • " + releaseURL] {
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
    print("No usable iOS PickView session discovered")
    exit(1)
  }
  withExtendedLifetime(discovery) {}
}
