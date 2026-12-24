import Foundation

let usage = """
  RemoveMacAI \(version)
  Turns Apple Intelligence off and deletes its models. Optional tweaks turn off
  analytics, ads and the rest. Every change can be undone.

  Apple Intelligence
    removemacai                 show what is on, then turn it off (asks first)
    removemacai status          show what is on and how much space the models take
    removemacai doctor [--json] run a read-only health check on this Mac
    removemacai off [options]   turn it off without the overview
        --keep a,b              leave these features on (names: removemacai features)
        --dry-run               show what would change, change nothing
        --yes                   do not ask
    removemacai on              turn Apple Intelligence back on, keep the other tweaks
    removemacai features [--json]  list the feature names

  Debloat
    removemacai tweaks [--json]           list every tweak and whether it is applied
    removemacai apply <names> [options]   apply tweaks
        --preset recommended|privacy      apply a preset, Apple Intelligence off included
        --dry-run, --yes
    removemacai undo <names>              undo tweaks
    removemacai background [off|on <labels>]
                                          other apps' background items
    removemacai clean [<names>]           show space to get back, move some to the Trash
    removemacai permissions [--json]      which apps may use the camera, microphone, screen, files and more
    removemacai permissions --clean-up [--yes]  remove permissions left by apps that are gone
    removemacai large-files [--min <MB>]  the biggest files in your home folder
    removemacai duplicates [--min <MB>]   exact duplicate files in your home folder
    removemacai ghosts [--clean-up] [--dry-run] [--yes]
                                          data left in Library by uninstalled apps
    removemacai uninstall [<app>] [--dry-run] [--yes]
                                          remove an app and what it left in Library
    removemacai export <file.mobileconfig> [--preset p] [<names>] [--keep a,b] [--no-ai]
                                          write the profile for an MDM
        --for iphone|ipad                 write an iPhone (ios) or iPad (ipados) profile instead.
                                          It turns Apple Intelligence off. Models stay on the device.
    removemacai export-setup <file.json>  save your current choices to a JSON file
    removemacai import-setup <file.json> [--dry-run] [--yes]
                                          restore choices from a JSON file
    removemacai battery [status|set <50-100> [--gap <1-20>]|off]
                                          set a hardware battery charge limit via AppleSMC

    removemacai revert          undo everything RemoveMacAI changed
    removemacai update [--yes]  download, check and install the latest release
    removemacai app             open the RemoveMacAI app

  Pro (free)
    removemacai pro [status]              what is turned on
    removemacai pro watch on|off          put settings back after macOS updates
    removemacai pro clean on [<names>]|off
                                          move files that rebuild themselves to the Trash every Sunday

  """

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
  guard let i = args.firstIndex(of: name) else { return false }
  args.remove(at: i)
  return true
}
func option(_ name: String) -> String? {
  guard let i = args.firstIndex(of: name) else { return nil }
  guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
    Term.fail(name == "--keep" ? "--keep needs feature names" : "\(name) needs a value")
  }
  let value = args[i + 1]
  args.removeSubrange(i...(i + 1))
  return value
}
func unknownOption(in args: [String]) -> String? {
  args.first(where: { $0.hasPrefix("-") })
}
let knownCommands = [
  "status", "doctor", "off", "on", "revert", "features", "tweaks", "apply", "undo",
  "background", "clean", "large-files", "duplicates", "ghosts", "uninstall", "permissions", "battery", "update", "export", "export-setup", "import-setup", "pro", "selftest", "app", "help", "version",
]
func commandDistance(_ a: String, _ b: String) -> Int {
  let a = Array(a), b = Array(b)
  var row = Array(0...b.count)
  for (i, ca) in a.enumerated() {
    var next = [i + 1] + Array(repeating: 0, count: b.count)
    for (j, cb) in b.enumerated() {
      next[j + 1] = ca == cb ? row[j] : min(row[j], min(row[j + 1], next[j])) + 1
    }
    row = next
  }
  return row[b.count]
}
func suggestCommand(for name: String) -> String? {
  var closest: String?
  var closestDistance = Int.max
  for command in knownCommands {
    let distance = commandDistance(name, command)
    if distance < closestDistance { closest = command; closestDistance = distance }
  }
  return closestDistance <= 2 ? closest : nil
}
func unknownCommandMessage(_ name: String) -> String {
  var message = "unknown command \"\(name)\""
  if let hint = suggestCommand(for: name) { message += ". Did you mean \"\(hint)\"?" }
  return message
}
func mobileDeviceOption() -> Mobile.Device? {
  guard let name = option("--for") else { return nil }
  guard let device = Mobile.Device(argument: name) else {
    Term.fail("unknown device \"\(name)\". Use iphone, ios, ipad, or ipados")
  }
  return device
}

func presetOption() -> Preset? {
  guard let name = option("--preset") else { return nil }
  guard let preset = Preset(rawValue: name) else {
    Term.fail("there is no preset called \"\(name)\". Use recommended or privacy")
  }
  return preset
}

// Apple Intelligence starts at macOS 15.1.
let supportedOS = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 15, minorVersion: 1, patchVersion: 0))

// Opened from Finder: the app. With arguments, or from a bare binary: the CLI.
if args.isEmpty && Bundle.main.bundleURL.pathExtension == "app" || args.first == "app" {
  guard supportedOS else { Term.fail("RemoveMacAI needs macOS 15.1 or newer") }
  Shell.inApp = true
  RemoveMacAIApp.main()
  exit(0)
}

guard args.first == "selftest" || supportedOS else { Term.fail("RemoveMacAI needs macOS 15.1 or newer") }
if args.first != "selftest" { Pro.repairAgents() }

switch args.first {
case "status":
  args.removeFirst()
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  Commands.status()
case "doctor":
  args.removeFirst()
  let json = flag("--json")
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  exit(Doctor.command(json: json) ? 0 : 1)
case "off", nil:
  if !args.isEmpty { args.removeFirst() }
  let keep = Set((option("--keep") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let extra = args.first { Term.fail("unknown option \(extra)") }
  exit(Commands.off(keep: keep, dryRun: dryRun, yes: yes) ? 0 : 1)
case "revert":
  args.removeFirst()
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  Commands.revert()
case "on":
  args.removeFirst()
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  Commands.on()
case "features":
  args.removeFirst()
  let json = flag("--json")
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  Commands.features(json: json)
case "tweaks":
  args.removeFirst()
  let json = flag("--json")
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  TweakCommands.list(json: json)
case "apply":
  args.removeFirst()
  let preset = presetOption()
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  exit(TweakCommands.apply(ids: args, preset: preset, dryRun: dryRun, yes: yes) ? 0 : 1)
case "undo":
  args.removeFirst()
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  exit(TweakCommands.undo(ids: args, dryRun: dryRun, yes: yes) ? 0 : 1)
case "background":
  args.removeFirst()
  let yes = flag("--yes") || flag("-y")
  exit(TweakCommands.background(args, yes: yes) ? 0 : 1)
case "clean":
  args.removeFirst()
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  exit(TweakCommands.clean(ids: args, dryRun: dryRun, yes: yes) ? 0 : 1)
case "update":
  args.removeFirst()
  let yes = flag("--yes") || flag("-y")
  let dmg = option("--dmg")
  let appPath = option("--app")
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  let updateDone = DispatchSemaphore(value: 0)
  var updated = false
  Task.detached {
    updated = await SelfUpdate.command(yes: yes, dmg: dmg, appPath: appPath)
    updateDone.signal()
  }
  updateDone.wait()
  exit(updated ? 0 : 1)
case "permissions":
  args.removeFirst()
  let json = flag("--json")
  let cleanUp = flag("--clean-up")
  let yes = flag("--yes") || flag("-y")
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  exit(Permissions.command(json: json, cleanUp: cleanUp, yes: yes) ? 0 : 1)
case "battery":
  args.removeFirst()
  exit(BatteryLimit.command(args) ? 0 : 1)
case "large-files":
  args.removeFirst()
  let minimum = option("--min").map { value -> Int in
    guard let n = Int(value), n > 0 else { Term.fail("--min takes a size in MB, for example --min 1000") }
    return n
  }
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  exit(LargeFiles.command(minimumMB: minimum) ? 0 : 1)
case "duplicates":
  args.removeFirst()
  let minimum = option("--min").map { value -> Int in
    guard let n = Int(value), n > 0 else { Term.fail("--min takes a size in MB, for example --min 100") }
    return n
  }
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  exit(DuplicateFiles.command(minimumMB: minimum) ? 0 : 1)
case "ghosts":
  args.removeFirst()
  let cleanUp = flag("--clean-up")
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  if let extra = args.first { Term.fail("unexpected argument \(extra)") }
  exit(GhostFiles.command(cleanUp: cleanUp, dryRun: dryRun, yes: yes) ? 0 : 1)
case "uninstall":
  args.removeFirst()
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  if args.count > 1 { Term.fail("name one app. Put a name with spaces in quotes") }
  exit(Uninstaller.command(query: args.first, dryRun: dryRun, yes: yes) ? 0 : 1)
case "export":
  args.removeFirst()
  let preset = presetOption()
  let keep = Set((option("--keep") ?? "").split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty })
  let noAI = flag("--no-ai")
  let device = mobileDeviceOption()
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  guard let path = args.first else { Term.fail("name the file to write, for example: removemacai export RemoveMacAI.mobileconfig") }
  TweakCommands.export(path: path, ids: Array(args.dropFirst()), preset: preset, keepAI: keep, noAI: noAI, device: device)
case "export-setup":
  args.removeFirst()
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  guard let path = args.first else { Term.fail("name the file to write, for example: removemacai export-setup setup.json") }
  if args.count > 1 { Term.fail("unexpected argument \(args[1])") }
  exit(SetupBackup.exportCommand(path: path) ? 0 : 1)
case "import-setup":
  args.removeFirst()
  let dryRun = flag("--dry-run")
  let yes = flag("--yes") || flag("-y")
  if let bad = unknownOption(in: args) { Term.fail("unknown option \(bad)") }
  guard let path = args.first else { Term.fail("name the file to read, for example: removemacai import-setup setup.json") }
  if args.count > 1 { Term.fail("unexpected argument \(args[1])") }
  exit(SetupBackup.importCommand(path: path, dryRun: dryRun, yes: yes) ? 0 : 1)
case "updates":
  Updates.weeklyCheck()

case "pro":
  args.removeFirst()
  exit(Pro.command(args) ? 0 : 1)
case "selftest":
  exit(selfTest() ? 0 : 1)
case "--version", "-v", "version":
  print(version)
case "help", "--help", "-h":
  print(usage, terminator: "")
default:
  if let command = args.first { Term.fail(unknownCommandMessage(command)) }
  print(usage, terminator: "")
  exit(1)
}
