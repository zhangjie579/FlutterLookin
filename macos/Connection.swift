import Cocoa
import SwiftUI
import dnssd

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
  let label: String

  init?(_ line: Substring) {
    let fields = line.split(whereSeparator: { $0.isWhitespace })
    guard fields.count >= 2, let status = State(rawValue: String(fields[1])) else { return nil }
    let id = String(fields[0])
    serial = id
    state = status
    let model = fields.dropFirst(2).first { $0.hasPrefix("model:") }?
      .dropFirst(6).replacingOccurrences(of: "_", with: " ")
    let transport: String
    if id.hasPrefix("emulator-") {
      transport = "模拟器"
    } else if fields.contains(where: { $0.hasPrefix("usb:") }) {
      transport = "USB"
    } else if id.contains(":") || id.contains("._adb-tls-connect.") {
      transport = "无线"
    } else {
      transport = "ADB"
    }
    let suffix = status == .device ? "" : (status == .offline ? " · 离线" : " · 待授权")
    let title = model.map { "\($0) · \(id)" } ?? id
    label = "Android · \(transport)\(suffix) · \(title)"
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
  static func run(_ arguments: [String]) throws -> String {
    let env = ProcessInfo.processInfo.environment
    let paths =
      [
        env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"],
        NSHomeDirectory() + "/Library/Android/sdk",
      ].compactMap { $0 }.map { $0 + "/platform-tools/adb" }
      + ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
    guard let path = paths.first(where: FileManager.default.isExecutableFile) else {
      throw Failure("找不到 adb，请安装 Android SDK Platform-Tools")
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = pipe
    try task.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Failure(String(output.prefix(160))) }
    return output.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func devices() throws -> [AndroidDevice] {
    try run(["devices", "-l"]).split(separator: "\n").compactMap(AndroidDevice.init)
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
        + ["-s", "FlutterLookin:I", "flutter:I"])
    let urls = candidates(logs, scoped: !filter.isEmpty)
    guard !urls.isEmpty else { throw Failure("请在前台运行已接入 FlutterLookin 的 Debug 应用，或输入完整的会话地址") }
    return urls
  }

  static func candidates(_ logs: String, scoped: Bool) -> [URL] {
    var native: URL?
    var dart: URL?
    for line in logs.split(separator: "\n").reversed() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let tag = line[..<colon].trimmingCharacters(in: .whitespaces)
      guard tag == "I/flutter" || tag == "I/FlutterLookin" else { continue }
      let message = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      let isDart = tag == "I/flutter"
      let prefix = isDart ? "FlutterLookin • " : ""
      guard message.hasPrefix(prefix + "http://127.0.0.1:"),
        let url = try? parseAddress(String(message.dropFirst(prefix.count))),
        scoped || url.port == (isDart ? 47175 : 47176)
      else { continue }
      if isDart { dart = dart ?? url } else { native = native ?? url }
      if native != nil && dart != nil { break }
    }
    return [native, dart].compactMap { $0 }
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

struct IOSDevice {
  let name: String
  let udid: String
  let network: Bool
  var label: String { "iOS · \(name) · \(network ? "网络" : "USB") · \(udid.suffix(6))" }

  static func connections() -> [String: Bool] {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return [:] }
    defer { close(descriptor) }
    var timeout = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSignal: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array("/var/run/usbmuxd".utf8CString)
    withUnsafeMutableBytes(of: &address.sun_path) { target in
      path.withUnsafeBytes { target.copyBytes(from: $0) }
    }
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard connected == 0,
      let body = try? PropertyListSerialization.data(
        fromPropertyList: [
          "MessageType": "ListDevices", "ClientVersionString": "FlutterLookin", "ProgName": "FlutterLookin",
          "kLibUSBMuxVersion": 3,
        ], format: .xml, options: 0)
    else { return [:] }
    var packet = [UInt32(body.count + 16), 1, 8, 1].withUnsafeBytes { Data($0) }
    packet.append(body)
    let sent = packet.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
    guard sent == packet.count else { return [:] }
    func read(_ count: Int) -> Data? {
      var bytes = [UInt8](repeating: 0, count: count)
      var offset = 0
      while offset < count {
        let received = bytes.withUnsafeMutableBytes {
          recv(descriptor, $0.baseAddress!.advanced(by: offset), count - offset, 0)
        }
        guard received > 0 else { return nil }
        offset += received
      }
      return Data(bytes)
    }
    guard let header = read(16) else { return [:] }
    let length = header.withUnsafeBytes {
      Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)))
    }
    guard (16...1_048_576).contains(length), let response = read(length - 16),
      let json = try? PropertyListSerialization.propertyList(from: response, format: nil) as? JSON,
      let list = json["DeviceList"] as? [JSON]
    else { return [:] }
    var result = [String: Bool]()
    for item in list {
      guard let properties = item["Properties"] as? JSON,
        let udid = properties["SerialNumber"] as? String,
        let type = properties["ConnectionType"] as? String
      else { continue }
      // Prefer USB if the same phone is also paired over Wi-Fi.
      result[udid] = (result[udid] ?? true) && type != "USB"
    }
    return result
  }

  static func devices() -> [IOSDevice] {
    let connections = connections()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: file) }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    task.arguments = ["devicectl", "list", "devices", "--timeout", "5", "--json-output", file.path]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    guard (try? task.run()) != nil else { return [] }
    task.waitUntilExit()
    guard task.terminationStatus == 0, let data = try? Data(contentsOf: file),
      let json = try? JSONSerialization.jsonObject(with: data) as? JSON,
      let result = json["result"] as? JSON, let devices = result["devices"] as? [JSON]
    else { return [] }
    return devices.compactMap { item in
      let properties = item["properties"] as? JSON ?? [:]
      let hardware = properties["hardware"] as? JSON ?? item["hardwareProperties"] as? JSON ?? [:]
      let state = properties["state"] as? JSON ?? item["deviceProperties"] as? JSON ?? [:]
      let connection =
        properties["connection"] as? JSON ?? item["connectionProperties"] as? JSON ?? [:]
      guard hardware["reality"] as? String == "physical",
        (connection["state"] as? String ?? connection["tunnelState"] as? String) == "connected",
        let udid = hardware["udid"] as? String, let name = state["name"] as? String
      else { return nil }
      return IOSDevice(
        name: name, udid: udid,
        network: connections[udid] ?? (connection["transportType"] as? String == "localNetwork"))
    }
  }
}

struct IOSSession {
  let url: URL
  let device: IOSDevice?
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
          guard error == 0, let context, let name, let type else { return }
          let owner = Unmanaged<IOSDiscovery>.fromOpaque(context).takeUnretainedValue()
          owner.update(
            Key(index: index, name: String(cString: name), type: String(cString: type)),
            added: flags & UInt32(kDNSServiceFlagsAdd) != 0)
        }, context)
      if result == 0, let browser {
        browsers.append(browser)
        DNSServiceSetDispatchQueue(browser, .main)
      }
    }
  }

  func stop() {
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
        guard error == 0, let context, let host, let txt else { return }
        let owner = Unmanaged<IOSDiscovery>.fromOpaque(context).takeUnretainedValue()
        guard let key = owner.queries.first(where: { $0.value == ref })?.key else { return }
        owner.resolved(
          key, host: String(cString: host), port: Int(UInt16(bigEndian: port)),
          txt: Data(bytes: txt, count: Int(length)))
      }, Unmanaged.passUnretained(self).toOpaque())
    if result == 0, let query {
      queries[key] = query
      DNSServiceSetDispatchQueue(query, .main)
    }
  }

  private func resolved(_ key: Key, host: String, port: Int, txt: Data) {
    func normalized(_ text: String) -> String {
      String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
    let local = key.index == if_nametoindex("lo0")
    let name = normalized(String(host.split(separator: ".").first ?? ""))
    let matches = physicalDevices.filter { normalized($0.name) == name }
    let phone = !local && matches.count == 1 ? matches.first : nil
    let http = key.type.hasPrefix("_flutterlookin.")
    guard let url = http ? Self.httpEndpoint(port: port, txt: txt) : Self.endpoint(port: port, txt: txt) else { return }
    // A phone's mDNS host name can differ from its display name. Verify the
    // authenticated endpoint through each paired device instead of guessing.
    let candidates: [IOSSession] = http
      ? (local ? [IOSSession(url: url, device: nil)] : physicalDevices.map { IOSSession(url: url, device: $0) })
      : (local || phone != nil ? [IOSSession(url: url, device: phone)] : [])
    checks[key]?.cancel()
    checks[key] = Task { @MainActor [weak self] in
      // The VM and DDS may advertise different ports for the very same app.
      // Check the actual transport and extension without taking a screenshot.
      for attempt in 0..<3 {
        for session in candidates {
          let identity = try? await Self.identify(session)
          guard !Task.isCancelled else { return }
          if let identity {
            self?.records[key] = (identity, session)
            self?.publish()
            self?.checks[key] = nil
            return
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
    }
  }

  private static func identify(_ session: IOSSession) async throws -> Identity {
    let tunnel = try IOSForward(session)
    defer { withExtendedLifetime(tunnel) {} }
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
  }

  private func publish() {
    var endpoints = [String: IOSSession]()
    var seen = Set<Identity>()
    for key in records.keys.sorted(by: {
      let a = $0.type.hasPrefix("_flutterlookin."), b = $1.type.hasPrefix("_flutterlookin.")
      return a != b ? a : $0.name < $1.name
    }) {
      guard let (identity, session) = records[key], seen.insert(identity).inserted else { continue }
      let app = key.name.replacingOccurrences(
        of: #" \([0-9]+\)$"#, with: "", options: .regularExpression)
      let label = "\(session.device?.label ?? "iOS · 模拟器") · \(app)"
      endpoints[endpoints[label] == nil ? label : "\(label) · \(identity.pid)"] = session
    }
    changed?(endpoints)
  }

  deinit { stop() }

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
