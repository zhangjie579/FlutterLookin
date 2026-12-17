import Cocoa
import SwiftUI
import dnssd
import SystemConfiguration

let product = "FlutterLookin"
let verificationDevice = ProcessInfo.processInfo.environment["FLUTTERLOOKIN_VERIFY_DEVICE"]

struct Failure: LocalizedError {
  let message: String
  init(_ text: String) { message = text }
  var errorDescription: String? { message }
}

struct AndroidDevice {
  enum State: String {
    case device, unauthorized, offline, authorizing
  }
  let serial: String
  let state: State
  var name: String
  var systemVersion: String?
  let transport: String
  var label: String {
    var parts = [name, systemVersion.map { "Android " + $0 } ?? "Android", transport]
    if state != .device { parts.append(state == .offline ? "离线" : "待授权") }
    return parts.joined(separator: " · ")
  }

  init?(_ line: Substring) {
    let fields = line.split(whereSeparator: { $0.isWhitespace })
    guard fields.count >= 2, let status = State(rawValue: String(fields[1])) else { return nil }
    let id = String(fields[0])
    serial = id
    state = status
    let model = fields.dropFirst(2).first { $0.hasPrefix("model:") }?
      .dropFirst(6).replacingOccurrences(of: "_", with: " ")
    if id.hasPrefix("emulator-") {
      transport = "模拟器"
    } else if fields.contains(where: { $0.hasPrefix("usb:") }) {
      transport = "USB"
    } else if id.contains(":") || id.contains("._adb-tls-connect.") {
      transport = "无线"
    } else {
      transport = "USB"
    }
    name = model ?? "Android 设备"
    systemVersion = nil
  }

  var instruction: String? {
    switch state {
    case .device: return nil
    case .offline: return "Android 设备离线，请重新连接后刷新设备列表"
    case .unauthorized, .authorizing: return "请解锁手机并允许 USB 调试，然后刷新设备列表"
    }
  }
}

enum ADB {
  private static var sdkRoots: [String] {
    let env = ProcessInfo.processInfo.environment
    return [env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"], NSHomeDirectory() + "/Library/Android/sdk"].compactMap { $0 }
  }

  static func run(_ arguments: [String]) throws -> String {
    let paths = sdkRoots.map { $0 + "/platform-tools/adb" } + ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
    guard let path = paths.first(where: FileManager.default.isExecutableFile) else {
      throw Failure("找不到 adb，请安装 Android SDK Platform-Tools")
    }
    return try execute(path, arguments)
  }

  private static func execute(_ path: String, _ arguments: [String]) throws -> String {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    try task.run()
    let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
    defer { timeout.cancel() }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Failure(String(output.prefix(160))) }
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func devices() throws -> [AndroidDevice] {
    try run(["devices", "-l"]).split(separator: "\n").compactMap(AndroidDevice.init).map { device in
      guard device.state == .device else { return device }
      var device = device
      let properties = (try? run(["-s", device.serial, "shell", "getprop"])) ?? ""
      let name = try? run(["-s", device.serial, "shell", "settings", "get", "global", "device_name"])
      if let name, !name.isEmpty, name != "null" { device.name = name }
      device.systemVersion = property("ro.build.version.release", in: properties)
      return device
    }
  }

  static func property(_ key: String, in properties: String) -> String? {
    let prefix = "[" + key + "]: ["
    guard let line = properties.split(separator: "\n").first(where: { $0.hasPrefix(prefix) && $0.hasSuffix("]") }) else { return nil }
    let value = String(line.dropFirst(prefix.count).dropLast())
    return value.isEmpty ? nil : value
  }

  static func processPackage(pid: Int, in processes: String) -> String? {
    guard let line = processes.split(separator: "\n").first(where: { $0.split(whereSeparator: \.isWhitespace).first == Substring(String(pid)) }),
      let process = line.split(whereSeparator: \.isWhitespace).last else { return nil }
    let package = String(process.split(separator: ":").first ?? "")
    return package.range(of: #"^[a-zA-Z0-9_]+(?:\.[a-zA-Z0-9_]+)+$"#, options: .regularExpression) != nil ? package : nil
  }

  static func applicationLabel(in badging: String) -> String? {
    let prefix = "application-label:'"
    guard let line = badging.split(separator: "\n").first(where: { $0.hasPrefix(prefix) && $0.hasSuffix("'") }) else { return nil }
    let label = String(line.dropFirst(prefix.count).dropLast())
    return label.isEmpty ? nil : label
  }

  static func applicationName(_ serial: String, pid: Int) -> String? {
    guard let processes = try? run(["-s", serial, "shell", "ps", "-A", "-o", "PID,NAME"]),
      let package = processPackage(pid: pid, in: processes) else { return nil }
    // Resolve the actual serving process, rather than whichever app happens
    // to be foreground by the time the metadata request completes.
    let tools = sdkRoots.flatMap { root -> [String] in
      let folder = root + "/build-tools"
      return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
        .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        .flatMap { [folder + "/" + $0 + "/aapt", folder + "/" + $0 + "/aapt2"] }
    }
    guard let tool = tools.first(where: FileManager.default.isExecutableFile),
      let paths = try? run(["-s", serial, "shell", "pm", "path", package]),
      let entry = paths.split(separator: "\n").first(where: { $0.hasPrefix("package:") && $0.hasSuffix("/base.apk") })
        ?? paths.split(separator: "\n").first(where: { $0.hasPrefix("package:") && $0.hasSuffix(".apk") })
    else { return package }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let apk = folder.appendingPathComponent("base.apk").path
      _ = try run(["-s", serial, "pull", String(entry.dropFirst(8)), apk])
      return applicationLabel(in: try execute(tool, ["dump", "badging", apk])) ?? package
    } catch { return package }
  }

  static func addresses(_ device: String, manual: String) throws -> [URL] {
    if !manual.isEmpty { return [try parseAddress(manual)] }
    let activities = try? run(["-s", device, "shell", "dumpsys", "activity", "activities"])
    let top = activities?.split(separator: "\n").first {
      $0.contains("topResumedActivity=") || $0.contains("mResumedActivity:")
    }
    let pkg = top?.split(separator: " ").first { $0.contains("/") }?.split(separator: "/").first
    var filter = [String]()
    if let pkg, pkg.range(of: #"^[a-zA-Z0-9._]+$"#, options: .regularExpression) != nil,
      let pid = try? run(["-s", device, "shell", "pidof", String(pkg)]), Int(pid) != nil
    {
      filter = ["--pid", pid]
    }
    let logs = try run(
      ["-s", device, "logcat", "-d", "-v", "tag"] + filter
        + ["-s", "flutter:I"])
    let urls = candidates(logs, scoped: !filter.isEmpty)
    guard !urls.isEmpty else {
      throw Failure("未找到 FlutterLookin 会话。请将 Flutter 页面切到前台，确认已调用 start(enabled: true, screenshotKey: ...)、当前构建包含 INTERNET 权限且未屏蔽会话日志；也可输入完整会话地址")
    }
    return urls
  }

  static func candidates(_ logs: String, scoped: Bool) -> [URL] {
    for line in logs.split(separator: "\n").reversed() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let tag = line[..<colon].trimmingCharacters(in: .whitespaces)
      guard tag == "I/flutter" else { continue }
      let message = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      let prefix = "FlutterLookin • "
      guard message.hasPrefix(prefix + "http://127.0.0.1:"),
        let url = try? parseAddress(String(message.dropFirst(prefix.count))),
        scoped || url.port == 47175
      else { continue }
      return [url]
    }
    return []
  }

  static func parseAddress(_ input: String) throws -> URL {
    // A Release session can be copied directly from the Xcode console.
    let text = input.range(of: "FlutterLookin • ", options: .backwards).map {
      String(input[$0.upperBound...])
    } ?? input
    guard
      text.range(
        of: #"^http://127\.0\.0\.1:[0-9]{1,5}/[a-zA-Z0-9_-]+/$"#, options: .regularExpression)
        != nil,
      let url = URL(string: text), let remote = url.port, (1...65535).contains(remote)
    else {
      throw Failure("请粘贴完整的 FlutterLookin HTTP 地址，包含端口、随机路径和末尾的 /")
    }
    return url
  }
}

final class Forward {
  let serial: String
  let local: Int?
  let url: URL

  init(_ serial: String, _ remote: URL) throws {
    self.serial = serial
    if serial == direct {
      local = nil
      url = remote
      return
    }
    let value = try ADB.run(["-s", serial, "forward", "tcp:0", "tcp:\(remote.port!)"])
    guard let number = Int(value) else { throw Failure("ADB 端口转发失败") }
    local = number
    var parts = URLComponents(url: remote, resolvingAgainstBaseURL: false)!
    parts.port = number
    url = parts.url!
  }

  deinit {
    guard let local else { return }
    _ = try? ADB.run(["-s", serial, "forward", "--remove", "tcp:\(local)"])
  }
}

// macOS owns usbmuxd. Once Connect succeeds, this socket carries the
// device's length-prefixed lockdownd plist protocol instead of mux packets.
private final class USBMuxConnection {
  private let descriptor: Int32

  init(path socketPath: String = "/var/run/usbmuxd") throws {
    descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw Failure("无法创建 usbmuxd 连接") }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let path = Array(socketPath.utf8CString)
    guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else {
      close(descriptor)
      throw Failure("usbmuxd socket 路径过长")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { target in
      path.withUnsafeBytes { target.copyBytes(from: $0) }
    }
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard connected == 0 else {
      close(descriptor)
      throw Failure("无法连接 macOS usbmuxd")
    }
  }

  deinit { close(descriptor) }

  private func write(_ data: Data) throws {
    var offset = 0
    while offset < data.count {
      let sent = data.withUnsafeBytes {
        send(descriptor, $0.baseAddress!.advanced(by: offset), $0.count - offset, 0)
      }
      if sent < 0 && errno == EINTR { continue }
      guard sent > 0 else { throw Failure("设备信息请求发送失败") }
      offset += sent
    }
  }

  private func read(_ count: Int) throws -> Data {
    guard (0...1_048_576).contains(count) else { throw Failure("设备信息响应长度无效") }
    var data = Data(count: count)
    var offset = 0
    while offset < count {
      let received = data.withUnsafeMutableBytes {
        recv(descriptor, $0.baseAddress!.advanced(by: offset), count - offset, 0)
      }
      if received < 0 && errno == EINTR { continue }
      guard received > 0 else { throw Failure("设备信息响应超时或已断开") }
      offset += received
    }
    return data
  }

  private func plist(_ data: Data) throws -> JSON {
    guard let value = try PropertyListSerialization.propertyList(from: data, format: nil) as? JSON
    else { throw Failure("设备信息响应无效") }
    return value
  }

  func request(_ request: JSON) throws -> JSON {
    let body = try PropertyListSerialization.data(
      fromPropertyList: request.merging([
        "ClientVersionString": "FlutterLookin", "ProgName": "FlutterLookin", "kLibUSBMuxVersion": 3,
      ]) { value, _ in value }, format: .xml, options: 0)
    var packet = [UInt32(body.count + 16), 1, 8, 1].map { $0.littleEndian }.withUnsafeBytes { Data($0) }
    packet.append(body)
    try write(packet)
    let header = try read(16)
    let fields = header.withUnsafeBytes { bytes in
      (0..<4).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) }
    }
    guard fields[0] >= 16, fields[1] == 1, fields[2] == 8, fields[3] == 1
    else { throw Failure("usbmuxd 响应头无效") }
    return try plist(read(Int(fields[0]) - 16))
  }

  static func deviceInfo(id: Int, socketPath: String) throws -> [String: String] {
    let connection = try USBMuxConnection(path: socketPath)
    let result = try connection.request([
      "MessageType": "Connect", "DeviceID": id, "PortNumber": Int(UInt16(62078).bigEndian),
    ])
    guard result["Number"] as? Int == 0 else { throw Failure("无法连接手机 lockdownd") }
    var info = [String: String]()
    for key in ["DeviceName", "ProductType", "ProductVersion"] {
      do {
        let request = try PropertyListSerialization.data(fromPropertyList: [
          "Label": "FlutterLookin", "Request": "GetValue", "Key": key,
        ], format: .xml, options: 0)
        var packet = withUnsafeBytes(of: UInt32(request.count).bigEndian) { Data($0) }
        packet.append(request)
        try connection.write(packet)
        let header = try connection.read(4)
        let length = header.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) }
        let response = try connection.plist(connection.read(Int(length)))
        info[key] = IOSDevice.lockdownString(from: response)
      } catch {
        // Preserve earlier fields if the device disconnects during the query.
        break
      }
    }
    return info
  }
}

struct IOSDevice {
  let name: String
  let udid: String
  let network: Bool
  let productType: String?
  let productVersion: String?

  init(name: String, udid: String, network: Bool, productType: String? = nil, productVersion: String? = nil) {
    self.name = name
    self.udid = udid
    self.network = network
    self.productType = productType
    self.productVersion = productVersion
  }

  var id: String { "ios:" + udid }

  var label: String {
    let parts = [name, productVersion.map { "iOS " + $0 } ?? "iOS", network ? "无线" : "USB"]
    return parts.joined(separator: " · ")
  }

  static func devices(socketPath: String = "/var/run/usbmuxd") -> [IOSDevice] {
    guard let mux = try? USBMuxConnection(path: socketPath),
      let response = try? mux.request(["MessageType": "ListDevices"]),
      let data = try? PropertyListSerialization.data(fromPropertyList: response, format: .binary, options: 0)
    else { return [] }
    let entries = response["DeviceList"] as? [JSON] ?? []
    let names = UserDefaults.standard.dictionary(forKey: "iosDeviceNames") as? [String: String] ?? [:]
    var cachedInfo = UserDefaults.standard.dictionary(forKey: "iosDeviceInfo") as? [String: [String: String]] ?? [:]
    let devices = parseDevices(data).map { device -> IOSDevice in
      let entry = entries.first {
        guard let properties = $0["Properties"] as? JSON else { return false }
        return properties["SerialNumber"] as? String == device.udid
          && (properties["ConnectionType"] as? String == "Network") == device.network
      }
      let properties = entry?["Properties"] as? JSON
      let id = entry?["DeviceID"] as? Int ?? properties?["DeviceID"] as? Int
      let liveInfo = id.flatMap { try? USBMuxConnection.deviceInfo(id: $0, socketPath: socketPath) } ?? [:]
      var info = cachedInfo[device.udid] ?? [:]
      info.merge(liveInfo) { _, live in live }
      let name = info["DeviceName"] ?? (device.name == "iOS 设备" ? names[device.udid] : device.name) ?? device.name
      if name != "iOS 设备" { info["DeviceName"] = name }
      cachedInfo[device.udid] = info
      return IOSDevice(name: name, udid: device.udid, network: device.network,
        productType: info["ProductType"], productVersion: info["ProductVersion"])
    }
    // Retain names across a temporary lock or trust failure without retaining
    // unbounded device history. This cache never determines connection state.
    if cachedInfo.count > 64 { cachedInfo = cachedInfo.filter { key, _ in devices.contains { $0.udid == key } } }
    UserDefaults.standard.set(cachedInfo, forKey: "iosDeviceInfo")
    return devices
  }

  static func lockdownString(from response: JSON) -> String? {
    guard response["Error"] == nil, let name = response["Value"] as? String,
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return name
  }

  // usbmuxd is provided by macOS; listing attached devices needs no Xcode tools.
  static func parseDevices(_ data: Data) -> [IOSDevice] {
    guard let response = try? PropertyListSerialization.propertyList(from: data, format: nil) as? JSON,
      let list = response["DeviceList"] as? [JSON] else { return [] }
    var devices = [String: IOSDevice]()
    for item in list {
      guard let properties = item["Properties"] as? JSON,
        let udid = properties["SerialNumber"] as? String, !udid.isEmpty,
        let type = properties["ConnectionType"] as? String,
        type == "USB" || type == "Network" else { continue }
      // The same paired phone can appear on both transports. Prefer USB.
      if let existing = devices[udid], !existing.network { continue }
      let name = (properties["DeviceName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "iOS 设备"
      devices[udid] = IOSDevice(name: name, udid: udid, network: type == "Network")
    }
    return devices.values.sorted { $0.udid < $1.udid }
  }
}

struct IOSSession {
  let url: URL
  let device: IOSDevice?
  var appName: String? = nil
}

/// The app owns each USB tunnel and removes it when the session is disconnected.
final class IOSForward {
  let url: URL
  private let process = Process()

  init(_ session: IOSSession) throws {
    guard let device = session.device, let remote = session.url.port else {
      url = session.url
      return
    }
    let paths = ["/opt/homebrew/bin/iproxy", "/usr/local/bin/iproxy"]
    guard let executable = paths.first(where: FileManager.default.isExecutableFile) else {
      throw Failure("真机自动转发需要 iproxy，请安装 brew install libusbmuxd")
    }
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw Failure("无法分配本机转发端口") }
    var reserved = true
    defer { if reserved { close(descriptor) } }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bound == 0 else { throw Failure("无法分配本机转发端口") }
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &size) }
    }
    let local = Int(UInt16(bigEndian: address.sin_port))
    // Release the reservation immediately before iproxy binds it.
    shutdown(descriptor, SHUT_RDWR)
    var parts = URLComponents(url: session.url, resolvingAgainstBaseURL: false)!
    parts.host = "127.0.0.1"
    parts.port = local
    url = parts.url!
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = ["-u", device.udid, device.network ? "-n" : "-l", "\(local):\(remote)"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    // A bound socket must be closed before the child can use its port.
    close(descriptor)
    reserved = false
    try process.run()
    for _ in 0..<40 {
      guard process.isRunning else { throw Failure("iOS 端口转发失败，请确认设备已信任此 Mac") }
      let probe = socket(AF_INET, SOCK_STREAM, 0)
      if probe >= 0 {
        let connected = withUnsafePointer(to: &address) {
          $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
          }
        }
        close(probe)
        if connected == 0 { return }
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    process.terminate()
    throw Failure("iOS 端口转发启动超时")
  }

  deinit { if process.isRunning { process.terminate() } }
}

/// Flutter advertises VM ports and authentication paths through Bonjour.
final class IOSDiscovery {
  // Flutter can publish identical instance names on lo0 and the iPhone link.
  // Resolve on the interface that supplied each record, including removals.
  private struct Key: Hashable {
    let index: UInt32
    let name: String
    let type: String
  }
  private var browsers = [DNSServiceRef]()
  private var queries = [Key: DNSServiceRef]()
  private struct Identity: Hashable {
    let device: String?
    let pid: Int
  }
  private var records = [Key: (Identity, IOSSession)]()
  private var checks = [Key: Task<Void, Never>]()
  private var deadlines = [Key: Timer]()
  private var discoveryDeadline: Timer?
  var diagnostic: ((String) -> Void)?
  var physicalDevices = [IOSDevice]()
  var changed: (([String: IOSSession]) -> Void)?

  func start() {
    stop()
    let context = Unmanaged.passUnretained(self).toOpaque()
    for type in ["_dartVmService._tcp", "_flutterlookin._tcp"] {
      var browser: DNSServiceRef?
      let result = DNSServiceBrowse(
        &browser, 0, 0, type, "local.",
        {
          _, flags, index, error, name, type, _, context in
          guard let context else { return }
          let owner = Unmanaged<IOSDiscovery>.fromOpaque(context).takeUnretainedValue()
          guard error == 0 else {
            owner.report("Bonjour 浏览失败（DNS-SD \(error)），可输入服务名直接解析或输入 HTTP 地址")
            return
          }
          guard let name, let type else { return }
          owner.update(
            Key(index: index, name: String(cString: name), type: String(cString: type)),
            added: flags & UInt32(kDNSServiceFlagsAdd) != 0)
        }, context)
      if result == 0, let browser {
        browsers.append(browser)
        DNSServiceSetDispatchQueue(browser, .main)
      } else {
        report("Bonjour 浏览启动失败：\(type)（DNS-SD \(result)）")
      }
    }
    let known = UserDefaults.standard.dictionary(forKey: "iosBonjourServices") as? [String: [String]] ?? [:]
    for (type, names) in known where ["_dartVmService._tcp", "_flutterlookin._tcp"].contains(type) {
      for name in names.suffix(8) { resolveService(named: name, type: type) }
    }
    discoveryDeadline = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
      guard let self, self.records.isEmpty, self.checks.isEmpty else { return }
      self.report("Bonjour 尚未发现可用 iOS 会话，可输入完整 HTTP 地址或已知服务实例名")
    }
  }

  // Resolve does not depend on Browse enumerating the service first.
  func resolveService(named name: String, type: String = "_flutterlookin._tcp") {
    guard !name.isEmpty, name.utf8.count <= 63,
      ["_dartVmService._tcp", "_flutterlookin._tcp"].contains(type) else {
      report("Bonjour 服务实例名无效，请输入完整实例名（含 · PID）")
      return
    }
    let key = Key(index: 0, name: name, type: type)
    // A resolved record can outlive a failed verification; allow manual retry.
    if records[key] == nil && checks[key] == nil,
      let query = queries.removeValue(forKey: key) {
      deadlines.removeValue(forKey: key)?.invalidate()
      DNSServiceRefDeallocate(query)
    }
    update(key, added: true)
  }

  private func report(_ message: String) {
    NSLog("FlutterLookin: %@", message)
    diagnostic?(message)
  }

  func stop() {
    discoveryDeadline?.invalidate()
    discoveryDeadline = nil
    deadlines.values.forEach { $0.invalidate() }
    deadlines.removeAll()
    checks.values.forEach { $0.cancel() }
    checks.removeAll()
    browsers.forEach { DNSServiceRefDeallocate($0) }
    browsers.removeAll()
    for query in queries.values { DNSServiceRefDeallocate(query) }
    queries.removeAll()
    records.removeAll()
  }

  private func update(_ key: Key, added: Bool) {
    if !added {
      deadlines.removeValue(forKey: key)?.invalidate()
      checks.removeValue(forKey: key)?.cancel()
      if let query = queries.removeValue(forKey: key) { DNSServiceRefDeallocate(query) }
      records.removeValue(forKey: key)
      publish()
      return
    }
    guard queries[key] == nil else { return }
    var query: DNSServiceRef?
    let result = DNSServiceResolve(
      &query, 0, key.index, key.name, key.type, "local.",
      {
        ref, _, _, error, _, host, port, length, txt, context in
        guard let context else { return }
        let owner = Unmanaged<IOSDiscovery>.fromOpaque(context).takeUnretainedValue()
        guard let key = owner.queries.first(where: { $0.value == ref })?.key else { return }
        owner.deadlines.removeValue(forKey: key)?.invalidate()
        guard error == 0, let host, let txt else {
          owner.report("Bonjour 解析失败：\(key.name)（DNS-SD \(error)）")
          if let query = owner.queries.removeValue(forKey: key) { DNSServiceRefDeallocate(query) }
          return
        }
        owner.resolved(
          key, host: String(cString: host), port: Int(UInt16(bigEndian: port)),
          txt: Data(bytes: txt, count: Int(length)))
      }, Unmanaged.passUnretained(self).toOpaque())
    if result == 0, let query {
      queries[key] = query
      DNSServiceSetDispatchQueue(query, .main)
      deadlines[key] = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
        guard let self else { return }
        self.deadlines[key] = nil
        if let query = self.queries.removeValue(forKey: key) { DNSServiceRefDeallocate(query) }
        self.report("Bonjour 解析超时：\(key.name)，请检查广播和本地网络权限，或输入 HTTP 地址")
      }
    } else {
      report("Bonjour 解析启动失败：\(key.name)（DNS-SD \(result)）")
    }
  }

  private func resolved(_ key: Key, host: String, port: Int, txt: Data) {
    let localHost = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0.lowercased() + ".local." }
    let local = key.index == if_nametoindex("lo0") || host.lowercased() == localHost
    let http = key.type.hasPrefix("_flutterlookin.")
    guard let url = http ? Self.httpEndpoint(port: port, txt: txt) : Self.endpoint(port: port, txt: txt) else {
      report("Bonjour 服务记录无效：\(key.name)，缺少有效端口或会话路径")
      return
    }
    // usbmuxd need not supply a display name, and mDNS host names can differ.
    // Verify both HTTP and VM sessions through each attached device instead.
    let appName = Self.appName(from: key.name)
    let candidates = local ? [IOSSession(url: url, device: nil, appName: appName)]
      : physicalDevices.map { IOSSession(url: url, device: $0, appName: appName) }
        + (key.index == 0 ? [IOSSession(url: url, device: nil, appName: appName)] : [])
    checks[key]?.cancel()
    checks[key] = Task { @MainActor [weak self] in
      // The VM and DDS may advertise different ports for the very same app.
      // Check the actual transport and extension without taking a screenshot.
      var failures = Set<String>()
      for attempt in 0..<3 {
        for session in candidates {
          do {
            let identity = try await Self.identify(session)
            guard !Task.isCancelled else { return }
            self?.records[key] = (identity, session)
            var known = UserDefaults.standard.dictionary(forKey: "iosBonjourServices") as? [String: [String]] ?? [:]
            known[key.type] = Array(((known[key.type] ?? []).filter { $0 != key.name } + [key.name]).suffix(8))
            UserDefaults.standard.set(known, forKey: "iosBonjourServices")
            self?.publish()
            self?.checks[key] = nil
            return
          } catch {
            guard !Task.isCancelled else { return }
            failures.insert("\(session.device?.label ?? "本机"): \(error.localizedDescription)")
          }
        }
        if attempt == 0 {
          self?.records[key] = nil
          self?.publish()
        }
        if attempt < 2 {
          try? await Task.sleep(nanoseconds: 1_000_000_000)
          guard !Task.isCancelled else { return }
        }
      }
      self?.checks[key] = nil
      if candidates.isEmpty { failures.insert("未找到已连接或已配对的 iOS 设备") }
      self?.report("iOS 会话验证失败：\(key.name) · " + failures.sorted().joined(separator: "；"))
    }
  }

  private static func identify(_ session: IOSSession) async throws -> Identity {
    let tunnel: IOSForward
    do { tunnel = try IOSForward(session) }
    catch { throw Failure("端口转发失败：" + error.localizedDescription) }
    defer { withExtendedLifetime(tunnel) {} }
    do {
      if session.url.scheme == "http" {
        let request = URLRequest(url: tunnel.url.appendingPathComponent("info"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
          let info = try JSONSerialization.jsonObject(with: data) as? JSON,
          info["service"] as? String == "FlutterLookin", info["platform"] as? String == "ios",
          let pid = info["pid"] as? Int, pid > 0 else { throw Failure("无效的 iOS HTTP 服务") }
        return Identity(device: session.device?.udid, pid: pid)
      }
      return try await withVM(tunnel.url, timeoutSeconds: 4) { vm, _, _ in
        guard vm["operatingSystem"] as? String == "ios", let pid = vm["pid"] as? Int, pid > 0
        else { throw Failure("无效的 iOS VM") }
        return Identity(device: session.device?.udid, pid: pid)
      }
    } catch {
      throw Failure("服务验证失败（手机端口不可达、服务已停止或会话无效）：" + error.localizedDescription)
    }
  }

  private func publish() {
    var endpoints = [String: IOSSession]()
    var seen = Set<Identity>()
    for key in records.keys.sorted(by: {
      let a = $0.type.hasPrefix("_flutterlookin."), b = $1.type.hasPrefix("_flutterlookin.")
      return a != b ? a : $0.name < $1.name
    }) {
      guard let (identity, session) = records[key], seen.insert(identity).inserted else { continue }
      let app = session.appName ?? key.name
      let label = "\(session.device?.label ?? "iOS · 模拟器") · \(app)"
      // Display text may be identical for two phones. Keep their complete
      // identities in the selection key; the UI formats labels separately.
      let key = identity.device.map { "ios-session:\($0):\(identity.pid)" } ?? label
      endpoints[endpoints[key] == nil ? key : "\(key) · \(identity.pid)"] = session
    }
    changed?(endpoints)
  }

  deinit { stop() }

  static func appName(from instance: String) -> String {
    instance.replacingOccurrences(of: #" \([0-9]+\)$"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #" · [0-9]+$"#, with: "", options: .regularExpression)
  }

  static func httpEndpoint(port: Int, txt: Data?) -> URL? {
    guard (1...65535).contains(port), let txt,
      let data = NetService.dictionary(fromTXTRecord: txt)["path"],
      let path = String(data: data, encoding: .utf8),
      path.range(of: #"^/[a-zA-Z0-9_-]+/$"#, options: .regularExpression) != nil else { return nil }
    return URL(string: "http://127.0.0.1:\(port)\(path)")
  }

  static func endpoint(port: Int, txt: Data?) -> URL? {
    guard
      (1...65535).contains(port), let txt,
      let code = authCode(txt), !code.isEmpty,
      code.range(of: #"^[a-zA-Z0-9_=-]+/?$"#, options: .regularExpression) != nil
    else { return nil }
    let path = code.hasSuffix("/") ? code : code + "/"
    return URL(string: "ws://127.0.0.1:\(port)/\(path)ws")
  }

  private static func authCode(_ txt: Data) -> String? {
    // Empty TXT values bridge to NSNull in Foundation's dictionary API.
    let bytes = [UInt8](txt)
    var offset = 0
    while offset < bytes.count {
      let length = Int(bytes[offset])
      offset += 1
      guard offset + length <= bytes.count else { return nil }
      let record = String(decoding: bytes[offset..<(offset + length)], as: UTF8.self)
      if record.hasPrefix("authCode=") { return String(record.dropFirst(9)) }
      offset += length
    }
    return nil
  }

}

// The connection supplies a reachable VM endpoint; capture invokes the FlutterLookin extension.
private typealias RPC = (String, String) async throws -> JSON

private func withVM<T>(
  _ url: URL, timeoutSeconds: UInt64,
  perform: (JSON, [String], RPC) async throws -> T
) async throws -> T {
  let session = URLSession(configuration: .ephemeral)
  let socket = session.webSocketTask(with: url)
  socket.maximumMessageSize = 64 * 1024 * 1024
  socket.resume()
  let timeout = Task {
    try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
    socket.cancel()
  }
  defer {
    timeout.cancel()
    session.invalidateAndCancel()
  }
  return try await withTaskCancellationHandler(
    operation: {
      func rpc(_ method: String, _ isolate: String = "") async throws -> JSON {
        let id = UUID().uuidString
        let request: JSON = [
          "jsonrpc": "2.0", "id": id, "method": method,
          "params": isolate.isEmpty ? [:] : ["isolateId": isolate],
        ]
        let bytes = try JSONSerialization.data(withJSONObject: request)
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
        while true {
          let data: Data
          switch try await socket.receive() {
          case .data(let d): data = d
          case .string(let s): data = Data(s.utf8)
          @unknown default: throw Failure("VM 数据无效")
          }
          guard let reply = try JSONSerialization.jsonObject(with: data) as? JSON,
            reply["id"] as? String == id
          else { continue }
          guard let result = reply["result"] as? JSON else {
            let error = reply["error"] as? JSON
            let detail = (error?["data"] as? JSON)?["details"] as? String
            throw Failure("\(method)：\(detail ?? error?["message"] as? String ?? "VM 请求失败")")
          }
          return result
        }
      }
      let vm = try await rpc("getVM")
      var engines = [String]()
      for item in vm["isolates"] as? [JSON] ?? [] {
        guard let id = item["id"] as? String, let info = try? await rpc("getIsolate", id),
          (info["extensionRPCs"] as? [String])?.contains("ext.flutterlookin.snapshot") == true
        else { continue }
        engines.append(id)
      }
      guard !engines.isEmpty else {
        throw Failure("未找到 FlutterLookin 扩展，请确认 Debug 应用已接入插件并完成启动")
      }
      return try await perform(vm, engines, rpc)
    }, onCancel: { socket.cancel() })
}

func vmSnapshot(_ url: URL, engine: String) async throws -> Snapshot {
  try await withVM(url, timeoutSeconds: 25) { _, engines, rpc in
    guard let id = engine.isEmpty ? engines.first : engines.first(where: { $0 == engine }) else {
      throw Failure("未找到 FlutterLookin 扩展，请确认 Debug 应用已接入插件并完成启动")
    }
    var json = try await rpc("ext.flutterlookin.snapshot", id)
    json["engine"] = id
    json["engines"] = engines
    return try Snapshot(JSONSerialization.data(withJSONObject: json))
  }
}
