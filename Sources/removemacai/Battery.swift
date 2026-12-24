import Foundation
import IOKit
import notify

/// Live battery reading from AppleSmartBattery (read-only, no root needed).
struct BatteryStatus: Equatable {
  var percent: Int
  var isCharging: Bool
  var externalConnected: Bool
  var designCapacity: Int
  var maxCapacity: Int
  var powerMilliwatts: Int

  var healthPercent: Int {
    guard designCapacity > 0, maxCapacity > 0 else { return 0 }
    return min(100, Int(round(Double(maxCapacity) / Double(designCapacity) * 100.0)))
  }

  var powerWatts: Double {
    Double(powerMilliwatts) / 1000.0
  }
}

/// Hardware charging control via AppleSMC (requires root to write).
enum BatterySMC {
  private static let structSize = 80
  private static let kSMCReadKey: UInt8 = 5
  private static let kSMCWriteKey: UInt8 = 6
  private static let kSMCGetKeyInfo: UInt8 = 9

  private static func fourCC(_ s: String) -> UInt32 {
    s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
  }

  private static func setU32(_ buf: inout [UInt8], _ off: Int, _ val: UInt32) {
    var v = val
    withUnsafeBytes(of: &v) { buf.replaceSubrange(off..<(off + 4), with: $0) }
  }

  private static func getU32(_ buf: [UInt8], _ off: Int) -> UInt32 {
    buf[off..<(off + 4)].withUnsafeBytes { $0.load(as: UInt32.self) }
  }

  private static func withConnection<T>(_ body: (io_connect_t) throws -> T) throws -> T {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { throw Failure("AppleSMC service is unavailable on this Mac.") }
    defer { IOObjectRelease(service) }
    var conn: io_connect_t = 0
    let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
    guard kr == kIOReturnSuccess else { throw Failure("Could not open AppleSMC (error \(kr)).") }
    defer { IOServiceClose(conn) }
    return try body(conn)
  }

  private static func call(_ conn: io_connect_t, _ inp: [UInt8]) -> (Int32, [UInt8]) {
    var out = [UInt8](repeating: 0, count: structSize)
    var outSize = structSize
    let r = inp.withUnsafeBytes { ip in
      out.withUnsafeMutableBytes { op in
        IOConnectCallStructMethod(conn, 2, ip.baseAddress, structSize, op.baseAddress, &outSize)
      }
    }
    return (r, out)
  }

  static func keyInfo(_ conn: io_connect_t, _ name: String) -> (size: UInt32, type: String)? {
    var inp = [UInt8](repeating: 0, count: structSize)
    setU32(&inp, 0, fourCC(name))
    inp[42] = kSMCGetKeyInfo
    let (r, out) = call(conn, inp)
    guard r == kIOReturnSuccess, out[40] == 0 else { return nil }
    let size = getU32(out, 28)
    let typeVal = getU32(out, 32)
    let typeStr = String(
      bytes: [UInt8((typeVal >> 24) & 0xFF), UInt8((typeVal >> 16) & 0xFF), UInt8((typeVal >> 8) & 0xFF), UInt8(typeVal & 0xFF)],
      encoding: .ascii) ?? "?"
    return size > 0 && size <= 32 ? (size, typeStr) : nil
  }

  private static func keySize(_ conn: io_connect_t, _ name: String) -> UInt32? {
    keyInfo(conn, name)?.size
  }

  private static func writeKey(_ conn: io_connect_t, _ name: String, bytes: [UInt8]) -> (ok: Bool, detail: String) {
    var inp = [UInt8](repeating: 0, count: structSize)
    setU32(&inp, 0, fourCC(name))
    inp[42] = kSMCGetKeyInfo
    let (r1, o1) = call(conn, inp)
    if r1 != kIOReturnSuccess || o1[40] != 0 {
      return (false, "\(name) info(r=0x\(String(r1, radix: 16)), res=\(o1[40]))")
    }
    let size = getU32(o1, 28)
    guard Int(size) == bytes.count else {
      return (false, "\(name) size=\(size) expected=\(bytes.count)")
    }
    var w = [UInt8](repeating: 0, count: structSize)
    setU32(&w, 0, fourCC(name))
    setU32(&w, 28, size)
    w[42] = kSMCWriteKey
    w.replaceSubrange(48..<(48 + bytes.count), with: bytes)
    let (r2, o2) = call(conn, w)
    if r2 == kIOReturnSuccess && o2[40] == 0 {
      return (true, "\(name) ok")
    }
    return (false, "\(name) write(r=0x\(String(r2, radix: 16)), res=\(o2[40]))")
  }

  /// Writes charging enable/disable to the supported AppleSMC key.
  /// Returns the key name used on success.
  static func setChargingEnabled(_ enabled: Bool) throws -> String {
    guard getuid() == 0 else {
      throw Failure("Root privileges are required to control charging via AppleSMC.")
    }
    return try withConnection { conn in
      var attempts: [String] = []
      // 1. Newer Apple Silicon (macOS 15+/26/27): CHTE (4 bytes)
      let chte = writeKey(conn, "CHTE", bytes: enabled ? [0x00, 0x00, 0x00, 0x00] : [0x01, 0x00, 0x00, 0x00])
      if chte.ok { return "CHTE" }
      attempts.append(chte.detail)
      // 2. Apple Silicon M1-M3: CH0B + CH0C (1 byte each)
      let b: UInt8 = enabled ? 0x00 : 0x02
      let ch0b = writeKey(conn, "CH0B", bytes: [b])
      let ch0c = writeKey(conn, "CH0C", bytes: [b])
      if ch0b.ok && ch0c.ok { return "CH0B/CH0C" }
      attempts.append(ch0b.detail)
      attempts.append(ch0c.detail)
      // 3. Fallback Apple Silicon charging inhibit key: CH0J (1 byte)
      let ch0j = writeKey(conn, "CH0J", bytes: [enabled ? 0x00 : 0x01])
      if ch0j.ok { return "CH0J" }
      attempts.append(ch0j.detail)
      // 4. Fallback CHLS (1 or 2 bytes) if present
      if let info = keyInfo(conn, "CHLS") {
        let bytes = info.size == 2 ? (enabled ? [UInt8(0x00), 0x00] : [UInt8(0x01), 0x00]) : [enabled ? UInt8(0x00) : 0x01]
        let chls = writeKey(conn, "CHLS", bytes: bytes)
        if chls.ok { return "CHLS" }
        attempts.append(chls.detail)
      } else {
        let chls = writeKey(conn, "CHLS", bytes: [enabled ? 0x00 : 0x01])
        attempts.append(chls.detail)
      }
      throw Failure("No writable SMC charging key: " + attempts.joined(separator: ", "))
    }
  }
}

/// Native macOS PowerUIAgent charge limit control (used on macOS 26/27 Apple Silicon
/// where direct AppleSMC writes return kIOReturnNotPrivileged even for root).
enum BatteryPowerUI {
  static let domain = "com.apple.smartcharging.topoffprotection" as CFString
  static let notifyName = "com.apple.smartcharging.defaultschanged"

  static func setLimit(_ limit: Int, enabled: Bool) throws -> String {
    guard getuid() == 0 else {
      throw Failure("Root privileges are required to update PowerUIAgent charge limits.")
    }
    let clamped = max(10, min(100, limit))
    let state = NSNumber(value: enabled ? 1 : 0)
    let target = NSNumber(value: enabled ? clamped : 100)
    CFPreferencesSetValue("MCLFeatureState" as CFString, state, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSetValue("mclLimitValue" as CFString, target, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
      throw Failure("Could not save PowerUIAgent charge limit preferences.")
    }
    notify_post(notifyName)
    return "PowerUIAgent"
  }
}

/// Manages a lightweight LaunchDaemon that enforces a user-chosen battery charge limit.
enum BatteryLimit {
  static let label = "io.github.motobwi.removemacai.battery"
  static let daemonPlist = "/Library/LaunchDaemons/\(label).plist"
  static let configDir = "/Library/Application Support/RemoveMacAI"
  static let configURL = URL(fileURLWithPath: configDir + "/battery.json")
  static let stateURL = URL(fileURLWithPath: configDir + "/battery-state.json")

  static let minLimit = 50
  static let maxLimit = 100
  static let defaultLimit = 80
  static let defaultGap = 5

  struct Config: Codable, Equatable {
    var enabled: Bool
    var limit: Int
    var gap: Int

    var resumeAt: Int { max(minLimit - 10, limit - gap) }
  }

  struct RuntimeState: Codable, Equatable {
    var chargingPaused: Bool = false
    var smcKey: String?
    var lastLimit: Int?
    var lastPercent: Int?
    var lastUpdated: Date?
    var lastError: String?
  }

  /// Pure hysteresis check: returns whether charging should be enabled.
  /// Stops at `percent >= limit`, resumes at `percent <= limit - gap`.
  static func shouldCharge(percent: Int, wasPaused: Bool, limit: Int, gap: Int) -> Bool {
    if limit >= 100 { return true }
    if percent >= limit { return false }
    if percent <= limit - max(1, gap) { return true }
    return !wasPaused
  }

  /// Reads live battery status via IOKit AppleSmartBattery.
  static func status() -> BatteryStatus? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    var props: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess,
      let dict = props?.takeRetainedValue() as? [String: Any]
    else { return nil }

    let percent = dict["CurrentCapacity"] as? Int ?? 0
    let isCharging = dict["IsCharging"] as? Bool ?? false
    let external = dict["ExternalConnected"] as? Bool ?? false
    let batteryData = dict["BatteryData"] as? [String: Any] ?? [:]
    let design = batteryData["DesignCapacity"] as? Int ?? 0
    let maxCap = batteryData["AppleRawMaxCapacity"] as? Int ?? (dict["MaxCapacity"] as? Int ?? 0)
    let power = batteryData["BatteryPower"] as? Int ?? 0
    return BatteryStatus(
      percent: percent,
      isCharging: isCharging,
      externalConnected: external,
      designCapacity: design,
      maxCapacity: maxCap,
      powerMilliwatts: power)
  }

  static func loadConfig() -> Config? {
    guard let data = try? Data(contentsOf: configURL) else { return nil }
    return try? JSONDecoder().decode(Config.self, from: data)
  }

  static func loadState() -> RuntimeState {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: stateURL),
      let state = try? decoder.decode(RuntimeState.self, from: data)
    else { return RuntimeState() }
    return state
  }

  static func saveState(_ state: RuntimeState) {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
    try? encoder.encode(state).write(to: stateURL, options: .atomic)
  }

  static var isDaemonInstalled: Bool {
    FileManager.default.fileExists(atPath: daemonPlist)
  }

  /// Generates the LaunchDaemon plist running `battery daemon` every 60 seconds.
  static func daemonPlistData(binary: String) -> Data {
    let dict: [String: Any] = [
      "Label": label,
      "ProgramArguments": [binary, "battery", "daemon"],
      "RunAtLoad": true,
      "StartInterval": 60,
      "ProcessType": "Background",
      "StandardErrorPath": configDir + "/battery.log",
    ]
    return (try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)) ?? Data()
  }

  /// Enables or updates the battery charge limit daemon (one admin prompt).
  static func enable(limit: Int, gap: Int = defaultGap) -> String? {
    let clampedLimit = max(minLimit, min(maxLimit, limit))
    let clampedGap = max(1, min(20, gap))
    let config = Config(enabled: true, limit: clampedLimit, gap: clampedGap)
    guard let configData = try? JSONEncoder().encode(config) else {
      return String(localized: "Could not encode battery configuration.")
    }
    let plistData = daemonPlistData(binary: Pro.binary)
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("removemacai-battery-\(UUID().uuidString)")
    let tmpConfig = tmpDir.appendingPathComponent("battery.json")
    let tmpPlist = tmpDir.appendingPathComponent("battery.plist")
    do {
      try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
      try configData.write(to: tmpConfig)
      try plistData.write(to: tmpPlist)
    } catch {
      return error.localizedDescription
    }
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let commands = [
      "/bin/mkdir -p \(Shell.quote(configDir))",
      "/bin/cp \(Shell.quote(tmpConfig.path)) \(Shell.quote(configURL.path))",
      "/bin/chmod 644 \(Shell.quote(configURL.path))",
      "/bin/cp \(Shell.quote(tmpPlist.path)) \(Shell.quote(daemonPlist))",
      "/bin/chmod 644 \(Shell.quote(daemonPlist))",
      "/usr/sbin/chown root:wheel \(Shell.quote(daemonPlist))",
      "/bin/launchctl bootout system/\(label) 2>/dev/null || true",
      "/bin/launchctl bootstrap system \(Shell.quote(daemonPlist))",
    ]
    let run = Shell.admin(commands, prompt: String(localized: "RemoveMacAI needs your password to set up the battery charge limit."))
    return run.ok ? nil : Shell.adminError(run)
  }

  /// Disables the daemon and restores normal charging via AppleSMC (one admin prompt).
  static func disable() -> String? {
    let restore = "\(Shell.quote(Pro.binary)) battery restore 2>/dev/null || true"
    let commands = [
      "/bin/launchctl bootout system/\(label) 2>/dev/null || true",
      "/bin/rm -f \(Shell.quote(daemonPlist))",
      restore,
      "/bin/rm -f \(Shell.quote(configURL.path)) \(Shell.quote(stateURL.path))",
    ]
    let run = Shell.admin(commands, prompt: String(localized: "RemoveMacAI needs your password to turn off the battery charge limit and restore normal charging."))
    return run.ok ? nil : Shell.adminError(run)
  }

  /// One-shot tick executed by launchd as root every 60 seconds.
  static func daemonTick() -> Bool {
    guard let config = loadConfig(), config.enabled else {
      _ = restoreCharging()
      return true
    }
    guard let batt = status() else { return false }
    var state = loadState()
    let allowCharge = shouldCharge(
      percent: batt.percent,
      wasPaused: state.chargingPaused,
      limit: config.limit,
      gap: config.gap)
    let wantPaused = !allowCharge
    let limitChanged = state.lastLimit != config.limit
    let needsPowerUI = state.smcKey == "PowerUIAgent"
    let needsPowerUIWrite = needsPowerUI && (limitChanged || (batt.isCharging && batt.percent >= config.limit))

    if needsPowerUI {
      if needsPowerUIWrite {
        do {
          let backend = try BatteryPowerUI.setLimit(config.limit, enabled: config.limit < 100)
          state.smcKey = backend
          state.lastLimit = config.limit
          state.chargingPaused = wantPaused
          state.lastError = nil
        } catch {
          state.lastError = "\(error)"
          state.lastPercent = batt.percent
          state.lastUpdated = Date()
          saveState(state)
          FileHandle.standardError.write(Data("battery daemon error: \(error)\n".utf8))
          return false
        }
      } else {
        state.chargingPaused = wantPaused
        state.lastError = nil
      }
    } else if wantPaused != state.chargingPaused || state.smcKey == nil || limitChanged {
      do {
        let key = try BatterySMC.setChargingEnabled(allowCharge)
        state.smcKey = key
        state.lastLimit = config.limit
        state.chargingPaused = wantPaused
        state.lastError = nil
      } catch let smcError {
        do {
          let backend = try BatteryPowerUI.setLimit(config.limit, enabled: config.limit < 100)
          state.smcKey = backend
          state.lastLimit = config.limit
          state.chargingPaused = wantPaused
          state.lastError = nil
        } catch let powerError {
          state.lastError = "\(smcError) | \(powerError)"
          state.lastPercent = batt.percent
          state.lastUpdated = Date()
          saveState(state)
          FileHandle.standardError.write(Data("battery daemon error: \(smcError) | \(powerError)\n".utf8))
          return false
        }
      }
    }
    state.lastError = nil
    state.lastPercent = batt.percent
    state.lastUpdated = Date()
    saveState(state)
    return true
  }

  /// Forces normal charging back on (called as root during disable/uninstall).
  static func restoreCharging() -> Bool {
    var restored = false
    if (try? BatterySMC.setChargingEnabled(true)) != nil {
      restored = true
    }
    if (try? BatteryPowerUI.setLimit(100, enabled: false)) != nil {
      restored = true
    }
    if !restored {
      FileHandle.standardError.write(Data("battery restore error: could not restore via AppleSMC or PowerUIAgent\n".utf8))
    }
    return restored
  }
}

extension BatteryLimit {
  /// removemacai battery [status|set <50-100> [--gap <1-20>]|off|daemon|restore]
  static func command(_ args: [String]) -> Bool {
    switch args.first {
    case nil, "status":
      Commands.header()
      guard let batt = status() else {
        print("No battery detected on this Mac.")
        return true
      }
      print(Term.bold("Battery"))
      print("  " + Term.pad("Charge", 24) + "\(batt.percent)%" + (batt.isCharging ? Term.green(" (charging)") : (batt.externalConnected ? Term.dim(" (on AC power)") : "")))
      if batt.designCapacity > 0 {
        print("  " + Term.pad("Health", 24) + "\(batt.healthPercent)% (\(batt.maxCapacity) / \(batt.designCapacity) mAh)")
      }
      if let config = loadConfig(), config.enabled {
        let state = loadState()
        print("  " + Term.pad("Charge limit", 24) + Term.green("\(config.limit)%") + Term.dim(" (resumes at \(config.resumeAt)%)"))
        print("  " + Term.pad("Charging state", 24) + (state.chargingPaused ? Term.yellow("paused at limit") : Term.green("allowed")))
        if let key = state.smcKey {
          print("  " + Term.pad("SMC key", 24) + Term.dim(key))
        }
        if let err = state.lastError, !err.isEmpty {
          print("  " + Term.pad("Last error", 24) + Term.yellow(err))
        }
      } else {
        print("  " + Term.pad("Charge limit", 24) + Term.dim("off"))
      }
      return true
    case "set":
      guard let raw = args.dropFirst().first, let value = Int(raw), (minLimit...maxLimit).contains(value) else {
        Term.fail("choose a limit between \(minLimit) and \(maxLimit), for example: removemacai battery set 80")
      }
      var gap = defaultGap
      if let idx = args.firstIndex(of: "--gap") {
        guard idx + 1 < args.count, let g = Int(args[idx + 1]), (1...20).contains(g) else {
          Term.fail("--gap takes a number between 1 and 20")
        }
        gap = g
      }
      if let problem = enable(limit: value, gap: gap) { Term.fail(problem) }
      print(Term.green("✓") + " Battery charge limit set to \(value)% (resumes at \(max(minLimit - 10, value - gap))%).")
      return true
    case "off":
      if let problem = disable() { Term.fail(problem) }
      print(Term.green("✓") + " Battery charge limit turned off. Normal charging restored.")
      return true
    case "daemon":
      return daemonTick()
    case "restore":
      return restoreCharging()
    default:
      Term.fail("unknown battery command \"\(args[0])\". Use status, set <50-100> or off")
    }
  }
}
