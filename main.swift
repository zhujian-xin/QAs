import SwiftUI
import AppKit
import Carbon

struct Action: Codable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    var cwd = "."
    var command = ""
    var description: String? = ""

    init(id: String = UUID().uuidString, name: String = "", cwd: String = ".", command: String = "", description: String? = "") {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.command = command
        self.description = description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = try c.decodeIfPresent(String.self, forKey: .id)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = rawId.isEmpty ? UUID().uuidString : rawId
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let rawCwd = try c.decodeIfPresent(String.self, forKey: .cwd)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "."
        self.cwd = rawCwd.isEmpty ? "." : rawCwd
        self.command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}
struct Project: Codable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    var path = ""
    var actions: [Action] = []

    init(id: String = UUID().uuidString, name: String = "", path: String = "", actions: [Action] = []) {
        self.id = id
        self.name = name
        self.path = path
        self.actions = actions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = try c.decodeIfPresent(String.self, forKey: .id)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = rawId.isEmpty ? UUID().uuidString : rawId
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        self.actions = try c.decodeIfPresent([Action].self, forKey: .actions) ?? []
    }
}
struct Library: Codable { var workspaces: [Project] }

struct ConfigBackup: Identifiable {
    let id: String
    let url: URL
    let date: Date
    let projectCount: Int
    let actionCount: Int

    var formattedDate: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }
}

enum BackupManager {
    static let maxBackups = 10
    static var directory: URL {
        storage.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
    }

    private static var fileDateFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }

    @discardableResult
    static func createBackup(projects: [Project]) -> URL? {
        guard !projects.isEmpty else { return nil }
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let stamp = fileDateFormatter.string(from: Date())
            let target = directory.appendingPathComponent("actions-backup-\(stamp).json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try encoder.encode(Library(workspaces: projects)).write(to: target, options: .atomic)
            pruneOldBackups()
            return target
        } catch {
            return nil
        }
    }

    static func pruneOldBackups() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let backupFiles = files
            .filter { $0.lastPathComponent.hasPrefix("actions-backup-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        if backupFiles.count > maxBackups {
            for old in backupFiles.dropFirst(maxBackups) {
                try? fm.removeItem(at: old)
            }
        }
    }

    static func listBackups() -> [ConfigBackup] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return []
        }
        let backupFiles = files
            .filter { $0.lastPathComponent.hasPrefix("actions-backup-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(maxBackups)

        let decoder = JSONDecoder()
        return backupFiles.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let lib = try? decoder.decode(Library.self, from: data) else { return nil }
            let name = url.deletingPathExtension().lastPathComponent
            let stamp = name.replacingOccurrences(of: "actions-backup-", with: "")
            let parsedDate = fileDateFormatter.date(from: stamp)
                ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? Date()
            let actionsCount = lib.workspaces.reduce(0) { $0 + $1.actions.count }
            return ConfigBackup(
                id: url.lastPathComponent,
                url: url,
                date: parsedDate,
                projectCount: lib.workspaces.count,
                actionCount: actionsCount
            )
        }
    }

    static func load(_ backup: ConfigBackup) throws -> [Project] {
        let data = try Data(contentsOf: backup.url)
        return try JSONDecoder().decode(Library.self, from: data).workspaces
    }
}

enum ConfigImporter {
    static let promptTemplate = """
    请分析当前项目目录（如 package.json、Makefile、go.mod、pubspec.yaml、README 等），为 QAs 生成一份纯 JSON 配置，直接输出 JSON 代码块，不要附加多余解释。

    格式要求：
    {
      "workspaces": [
        {
          "name": "项目名称",
          "path": "/项目根目录绝对路径",
          "actions": [
            {
              "name": "命令简称（如 dev、build、test）",
              "cwd": ".",
              "command": "实际执行的终端命令",
              "description": "一句话中文说明（选填）"
            }
          ]
        }
      ]
    }

    约束：
    1. path 必须是当前本机真实存在的绝对路径（以 / 开头）；
    2. cwd 为相对项目根目录的子目录，根目录填 "."；
    3. 优先提取最常用的开发启动、构建、测试命令，无需填写 id 字段。
    """

    static func stripCodeFences(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let nl = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: nl)...])
            }
            if let endFence = text.range(of: "```", options: .backwards) {
                text = String(text[..<endFence.lowerBound])
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parse(_ raw: String) -> Result<[Project], Error> {
        let cleaned = stripCodeFences(raw)
        guard !cleaned.isEmpty, let data = cleaned.data(using: .utf8) else {
            return .failure(NSError(domain: "QAs", code: 1, userInfo: [NSLocalizedDescriptionKey: "请粘贴 JSON 内容"]))
        }
        let decoder = JSONDecoder()
        let decoded: [Project]
        if let lib = try? decoder.decode(Library.self, from: data) {
            decoded = lib.workspaces
        } else if let list = try? decoder.decode([Project].self, from: data) {
            decoded = list
        } else if let single = try? decoder.decode(Project.self, from: data) {
            decoded = [single]
        } else {
            return .failure(NSError(domain: "QAs", code: 2, userInfo: [NSLocalizedDescriptionKey: "JSON 格式无法识别，请确认包含 workspaces、项目数组或单个项目对象"]))
        }

        let normalized: [Project] = decoded.compactMap { project in
            let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = (project.path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            guard !name.isEmpty, path.hasPrefix("/") else { return nil }
            let validActions = project.actions.compactMap { action -> Action? in
                let aName = action.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let aCmd = action.command.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !aName.isEmpty, !aCmd.isEmpty else { return nil }
                let aCwd = action.cwd.trimmingCharacters(in: .whitespacesAndNewlines)
                return Action(
                    id: action.id.isEmpty ? UUID().uuidString : action.id,
                    name: aName,
                    cwd: aCwd.isEmpty ? "." : aCwd,
                    command: aCmd,
                    description: action.description?.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            return Project(id: project.id.isEmpty ? UUID().uuidString : project.id, name: name, path: path, actions: validActions)
        }

        guard !normalized.isEmpty else {
            return .failure(NSError(domain: "QAs", code: 3, userInfo: [NSLocalizedDescriptionKey: "未解析到有效项目（每个项目需包含非空 name 和以 / 开头的 path）"]))
        }
        return .success(normalized)
    }
}
let storage = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QAs/actions.json")
let legacyStorage = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Quick Actions/actions.json")
let activeLedgerURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QAs/active_jobs.json")
let testing = CommandLine.arguments.contains("--check")

struct ActiveJobRecord: Codable {
    let actionID: String
    let pid: Int32
    let pgid: Int32
}

enum JobLedger {
    static func write(_ records: [ActiveJobRecord]) {
        let fm = FileManager.default
        let dir = activeLedgerURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if records.isEmpty {
            try? fm.removeItem(at: activeLedgerURL)
            return
        }
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: activeLedgerURL, options: .atomic)
        }
    }

    static func terminateProcess(pid: Int32, pgid: Int32) {
        let selfPGID = getpgrp()
        let selfPID = getpid()
        guard pid > 1, pid != selfPID else { return }
        if pgid > 1 && pgid != selfPGID {
            kill(-pgid, SIGTERM)
        } else {
            kill(pid, SIGTERM)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            if kill(pid, 0) == 0 {
                if pgid > 1 && pgid != selfPGID {
                    kill(-pgid, SIGKILL)
                } else {
                    kill(pid, SIGKILL)
                }
            }
        }
    }

    static func reapPreviousOrphans() {
        guard let data = try? Data(contentsOf: activeLedgerURL),
              let records = try? JSONDecoder().decode([ActiveJobRecord].self, from: data) else {
            return
        }
        try? FileManager.default.removeItem(at: activeLedgerURL)
        guard !records.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for rec in records {
                guard rec.pid > 1, kill(rec.pid, 0) == 0 else { continue }
                let out = ProcessScanner.runCapture("/bin/ps", ["-o", "ppid=", "-p", String(rec.pid)])
                let ppid = Int32(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
                // Only auto-reap if truly detached (PPID == 1) to guarantee zero false positives
                if ppid == 1 {
                    terminateProcess(pid: rec.pid, pgid: rec.pgid)
                }
            }
        }
    }
}

struct ProjectProcess: Identifiable, Hashable {
    enum Kind: Int {
        case orphan = 0
        case managed = 1
        case external = 2
    }
    let pid: Int32
    let ppid: Int32
    let pgid: Int32
    let elapsed: String
    let name: String
    let command: String
    let cwd: String
    let ports: [String]
    let kind: Kind
    let managedActionID: String?
    var id: Int32 { pid }
}

enum ProcessScanner {
    static func runCapture(_ executable: String, _ arguments: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func scan(projectPath: String, managedJobs: [(actionID: String, pid: Int32, pgid: Int32)]) -> [ProjectProcess] {
        let normRoot = URL(fileURLWithPath: projectPath).standardizedFileURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rootPath = "/" + normRoot
        guard rootPath.count > 1 else { return [] }

        let selfPID = getpid()
        let selfPGID = getpgrp()

        // 1. Batch fetch CWD of processes via lsof
        var cwdByPID: [Int32: String] = [:]
        let cwdOut = runCapture("/usr/sbin/lsof", ["-d", "cwd", "-F", "pn"])
        var curPID: Int32 = 0
        for line in cwdOut.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("p"), let p = Int32(line.dropFirst()) {
                curPID = p
            } else if line.hasPrefix("n"), curPID > 0 {
                cwdByPID[curPID] = String(line.dropFirst())
            }
        }

        // 2. Batch fetch listening TCP ports via lsof
        var portsByPID: [Int32: Set<String>] = [:]
        let portOut = runCapture("/usr/sbin/lsof", ["-iTCP", "-sTCP:LISTEN", "-P", "-n", "-F", "pn"])
        curPID = 0
        for line in portOut.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("p"), let p = Int32(line.dropFirst()) {
                curPID = p
            } else if line.hasPrefix("n"), curPID > 0 {
                let raw = String(line.dropFirst())
                if let colon = raw.lastIndex(of: ":") {
                    let port = String(raw[raw.index(after: colon)...])
                    if !port.isEmpty {
                        portsByPID[curPID, default: []].insert(":\(port)")
                    }
                }
            }
        }

        // 3. Parse ps output
        let psOut = runCapture("/bin/ps", ["-axo", "pid=,ppid=,pgid=,etime=,comm="])
        let argsOut = runCapture("/bin/ps", ["-axo", "pid=,args="])
        var argsByPID: [Int32: String] = [:]
        for line in argsOut.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.drop(while: { $0 == " " })
            guard let sp = trimmed.firstIndex(of: " "), let p = Int32(trimmed[..<sp]) else { continue }
            argsByPID[p] = String(trimmed[sp...]).trimmingCharacters(in: .whitespaces)
        }

        let managedByPGID: [Int32: String] = Dictionary(managedJobs.map { ($0.pgid, $0.actionID) }, uniquingKeysWith: { first, _ in first })
        let managedByPID: [Int32: String] = Dictionary(managedJobs.map { ($0.pid, $0.actionID) }, uniquingKeysWith: { first, _ in first })
        let ignoredBins: Set<String> = ["ps", "lsof", "QAs", "Finder", "Spotlight", "mdworker", "mdworker_shared", "mds", "mds_stores"]

        var results: [ProjectProcess] = []
        for line in psOut.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let pgid = Int32(parts[2]) else { continue }
            if pid == selfPID || pgid == selfPGID || pid <= 1 { continue }

            let elapsed = String(parts[3])
            let commRaw = String(parts[4])
            let binName = URL(fileURLWithPath: commRaw).lastPathComponent
            if ignoredBins.contains(binName) { continue }

            let cwd = cwdByPID[pid] ?? ""
            let args = argsByPID[pid] ?? commRaw
            let cwdMatch = (cwd == rootPath || cwd.hasPrefix(rootPath + "/"))
            let argsMatch = args.contains(rootPath)
            guard cwdMatch || argsMatch else { continue }

            let managedID = managedByPID[pid] ?? managedByPGID[pgid]
            let kind: ProjectProcess.Kind = managedID != nil ? .managed : (ppid == 1 ? .orphan : .external)
            let ports = Array(portsByPID[pid] ?? []).sorted()

            results.append(ProjectProcess(
                pid: pid,
                ppid: ppid,
                pgid: pgid,
                elapsed: elapsed,
                name: binName,
                command: args,
                cwd: cwd,
                ports: ports,
                kind: kind,
                managedActionID: managedID
            ))
        }

        return results.sorted { a, b in
            if a.kind.rawValue != b.kind.rawValue { return a.kind.rawValue < b.kind.rawValue }
            if a.ports.isEmpty != b.ports.isEmpty { return !a.ports.isEmpty }
            return a.pid < b.pid
        }
    }
}
extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return "#2563EB" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var contrastForeground: Color {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return .white }
        func linear(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.38 ? Color(red: 0.08, green: 0.10, blue: 0.14) : .white
    }
}

struct ThemePreset: Identifiable, Equatable {
    let id: String
    let name: String
    let subtitle: String
    let hex: String
    var color: Color { Color(hex: hex) }

    static let presets: [ThemePreset] = [
        ThemePreset(id: "blue", name: "经典蓝", subtitle: "业界通用", hex: "#2563EB"),
        ThemePreset(id: "indigo", name: "极光靛", subtitle: "现代效率", hex: "#4F46E5"),
        ThemePreset(id: "teal", name: "翡翠青", subtitle: "开发终端", hex: "#0F766E"),
        ThemePreset(id: "green", name: "森林绿", subtitle: "运维运行", hex: "#15803D"),
        ThemePreset(id: "amber", name: "琥珀橙", subtitle: "活力暖色", hex: "#C2570A"),
        ThemePreset(id: "rose", name: "玫瑰红", subtitle: "醒目强调", hex: "#E11D48")
    ]
    static let defaultID = "blue"
}

enum Theme {
    static let stop = Color(hex: "#D97706")
    static let danger = Color(hex: "#DC2626")
    static let terminalBg = Color(red: 0.07, green: 0.09, blue: 0.12)
    static let fieldBg = Color(nsColor: .textBackgroundColor)
    static func surfaceBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }
}

private struct ThemeAccentKey: EnvironmentKey {
    static let defaultValue: Color = ThemePreset.presets[0].color
}
private struct ThemeOnAccentKey: EnvironmentKey {
    static let defaultValue: Color = .white
}
extension EnvironmentValues {
    var themeAccent: Color {
        get { self[ThemeAccentKey.self] }
        set { self[ThemeAccentKey.self] = newValue }
    }
    var themeOnAccent: Color {
        get { self[ThemeOnAccentKey.self] }
        set { self[ThemeOnAccentKey.self] = newValue }
    }
}

final class Runner: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selected = ""
    @Published var logs: [String:String] = [:]
    @Published var state: [String:String] = [:]
    var startedAt: [String: Date] = [:]
    @Published var jobs: [String:Process] = [:]
    @Published var drawer = UserDefaults.standard.bool(forKey:"drawer")
    @Published var pinned = false
    @Published var shortcut = "⌥ Space"
    @Published var error = ""
    @Published var themePreset: String = UserDefaults.standard.string(forKey: "themePreset") ?? ThemePreset.defaultID
    @Published var customHex: String = UserDefaults.standard.string(forKey: "themeCustomHex") ?? ThemePreset.presets[0].hex
    var activeHex: String {
        if themePreset == "custom" { return customHex }
        return ThemePreset.presets.first(where: { $0.id == themePreset })?.hex ?? ThemePreset.presets[0].hex
    }
    var accent: Color { Color(hex: activeHex) }
    var onAccent: Color { accent.contrastForeground }
    var activeThemeName: String {
        if themePreset == "custom" { return "自定义" }
        return ThemePreset.presets.first(where: { $0.id == themePreset })?.name ?? ThemePreset.presets[0].name
    }
    func selectPreset(_ id: String) {
        themePreset = id
        UserDefaults.standard.set(id, forKey: "themePreset")
    }
    func setCustomColor(_ color: Color) {
        let hex = color.hexString
        customHex = hex
        themePreset = "custom"
        UserDefaults.standard.set("custom", forKey: "themePreset")
        UserDefaults.standard.set(hex, forKey: "themeCustomHex")
    }
    func resetTheme() {
        selectPreset(ThemePreset.defaultID)
    }
    @Published var restarting = Set<String>()
    @Published var restartCooldown = Set<String>()
    @Published var restartTurns: [String: Int] = [:]
    private var restartCooldownTimers: [String: DispatchWorkItem] = [:]

    private static func timeStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }
    var idleProjects: Set<String> {
        Set(projects.filter { project in
            !project.actions.contains { jobs[$0.id] != nil }
        }.map(\.id))
    }
    var defaultCollapsedProjects: Set<String> {
        var result = idleProjects
        if let (project, _) = current { result.remove(project.id) }
        return result
    }
    @Published var panelSession = 0
    var current: (Project,Action)? {
        for project in projects {
            if let action = project.actions.first(where:{$0.id == selected}) {return (project,action)}
        }
        return nil
    }
    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var pendingReload: DispatchWorkItem?
    private var lastSavedAt: Date = .distantPast

    private static func buildRuntimePath(base: String?) -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = []

        // Prefer newest installed nvm node bin if present (without hardcoding username/version)
        let nvmDir = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmDir) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            if let newest = sorted.first {
                candidates.append("\(nvmDir)/\(newest)/bin")
            }
        }
        candidates.append(contentsOf: [
            "\(home)/.volta/bin",
            "\(home)/.fnm/current/bin",
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/local/go/bin",
            "\(home)/go/bin",
            "\(home)/Library/Android/sdk/platform-tools"
        ])

        let current = base ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let existing = Set(current.split(separator: ":").map(String.init))
        let extras = candidates.filter { !existing.contains($0) && fm.fileExists(atPath: $0) }
        return extras.isEmpty ? current : (extras + [current]).joined(separator: ":")
    }

    private func ensureStorageReady() throws {
        let fm = FileManager.default
        let dir = storage.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: storage.path) {
            if fm.fileExists(atPath: legacyStorage.path) {
                try fm.copyItem(at: legacyStorage, to: storage)
                let legacyBackups = legacyStorage.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
                if fm.fileExists(atPath: legacyBackups.path) && !fm.fileExists(atPath: BackupManager.directory.path) {
                    try? fm.copyItem(at: legacyBackups, to: BackupManager.directory)
                }
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                try encoder.encode(Library(workspaces: [])).write(to: storage, options: .atomic)
            }
        }
    }

    private func startConfigWatcher() {
        let dirPath = storage.deletingLastPathComponent().path
        let fd = open(dirPath, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .extend], queue: DispatchQueue.global(qos: .utility))
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.pendingReload?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.reloadFromDiskIfExternal()
            }
            self.pendingReload = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        dirWatcher = source
    }

    private func reloadFromDiskIfExternal() {
        guard Date().timeIntervalSince(lastSavedAt) > 0.45 else { return }
        guard let data = try? Data(contentsOf: storage),
              let decoded = try? JSONDecoder().decode(Library.self, from: data) else { return }
        projects = decoded.workspaces
        if current == nil { selected = projects.flatMap(\.actions).first?.id ?? "" }
    }

    private func syncActiveLedger() {
        guard !testing else { return }
        let records = jobs.compactMap { (actionID, proc) -> ActiveJobRecord? in
            let pid = proc.processIdentifier
            guard pid > 1 else { return nil }
            let pgid = getpgid(pid)
            return ActiveJobRecord(actionID: actionID, pid: pid, pgid: pgid > 1 ? pgid : pid)
        }
        JobLedger.write(records)
    }

    func terminateAllJobs() {
        let selfPGID = getpgrp()
        for p in jobs.values where p.processIdentifier > 1 {
            let pid = p.processIdentifier
            let pgid = getpgid(pid)
            if pgid > 1 && pgid != selfPGID {
                kill(-pgid, SIGTERM)
            } else {
                kill(pid, SIGTERM)
            }
        }
        if !testing { JobLedger.write([]) }
    }

    init() {
        do {
            try ensureStorageReady()
            projects = try JSONDecoder().decode(Library.self, from: Data(contentsOf: storage)).workspaces
            selected = projects.flatMap(\.actions).first?.id ?? ""
        } catch {
            self.error = error.localizedDescription
        }
        if !testing {
            JobLedger.reapPreviousOrphans()
            startConfigWatcher()
        }
    }

    deinit {
        dirWatcher?.cancel()
    }

    func save(_ list:[Project]) {
        do {
            let dir = storage.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted,.withoutEscapingSlashes]
            lastSavedAt = Date()
            try encoder.encode(Library(workspaces:list)).write(to:storage,options:.atomic)
            projects = list
            if current == nil {selected = projects.flatMap(\.actions).first?.id ?? ""}
        } catch {self.error = error.localizedDescription}
    }

    func importProjects(_ incoming: [Project], replace: Bool) {
        if replace {
            BackupManager.createBackup(projects: projects)
            save(incoming)
            if let firstAction = incoming.flatMap(\.actions).first { selected = firstAction.id }
            return
        }
        var merged = projects
        var firstAddedActionID: String?
        for item in incoming {
            let normPath = URL(fileURLWithPath: item.path).standardizedFileURL.path
            if let idx = merged.firstIndex(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == normPath }) {
                var existing = merged[idx]
                for act in item.actions {
                    if let aIdx = existing.actions.firstIndex(where: { $0.name == act.name }) {
                        if jobs[existing.actions[aIdx].id] == nil {
                            var updated = act
                            updated.id = existing.actions[aIdx].id
                            existing.actions[aIdx] = updated
                        }
                    } else {
                        existing.actions.append(act)
                        if firstAddedActionID == nil { firstAddedActionID = act.id }
                    }
                }
                merged[idx] = existing
            } else {
                merged.append(item)
                if firstAddedActionID == nil { firstAddedActionID = item.actions.first?.id }
            }
        }
        save(merged)
        if let id = firstAddedActionID ?? incoming.flatMap(\.actions).first?.id {
            selected = id
        }
    }

    @discardableResult
    func restoreBackup(_ backup: ConfigBackup) -> Bool {
        guard jobs.isEmpty else { return false }
        do {
            let restored = try BackupManager.load(backup)
            save(restored)
            if let firstAction = restored.flatMap(\.actions).first { selected = firstAction.id }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func start(_ project:Project,_ action:Action, restarted: Bool = false) {
        let id = action.id
        guard jobs[id] == nil else {return}
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/bin/zsh")
        process.arguments = ["-lc",action.command]
        let folder = URL(fileURLWithPath:project.path,isDirectory:true)
        process.currentDirectoryURL = URL(fileURLWithPath:action.cwd,isDirectory:true,relativeTo:folder).standardizedFileURL
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Self.buildRuntimePath(base: env["PATH"])
        env["NO_COLOR"] = "1"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        logs[id] = restarted ? "[\(Self.timeStamp())] 已重新启动\n" : ""
        do {try process.run()} catch {logs[id] = error.localizedDescription;state[id] = "启动失败";return}
        startedAt[id] = Date()
        jobs[id] = process
        state[id] = "运行中"
        syncActiveLedger()
        DispatchQueue.global().async {
            var pending = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                pending.append(chunk)
                var end = pending.count
                if !chunk.isEmpty {
                    while end > 0 && end > pending.count-4 && String(data:pending.prefix(end),encoding:.utf8) == nil {end -= 1}
                    if end == pending.count-4 {end = pending.count}
                }
                let text = String(decoding:pending.prefix(end),as:UTF8.self).replacingOccurrences(of:"\\x1B\\[[0-9;?]*[a-zA-Z]",with:"",options:.regularExpression)
                pending = Data(pending.dropFirst(end))
                DispatchQueue.main.async {
                    self.logs[id] = String(((self.logs[id] ?? "") + text).suffix(120000))
                }
                if chunk.isEmpty {break}
            }
            process.waitUntilExit()
            DispatchQueue.main.async {
                self.startedAt[id] = nil
                self.jobs[id] = nil
                self.syncActiveLedger()
                if self.restarting.remove(id) != nil {
                    self.start(project, action, restarted: true)
                } else {
                    self.state[id] = self.state[id] == "停止中" ? "已停止" : (process.terminationStatus == 0 ? "已完成" : "退出码 \(process.terminationStatus)")
                }
            }
        }
    }
    func stop(_ id:String,restart:Bool = false) {
        guard let p = jobs[id] else {return}
        if restart {
            guard !restartCooldown.contains(id) else { return }
            restarting.insert(id)
            restartCooldown.insert(id)
            restartTurns[id, default: 0] += 1
            restartCooldownTimers[id]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.restartCooldown.remove(id)
                self?.restartCooldownTimers[id] = nil
            }
            restartCooldownTimers[id] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
            state[id] = "重启中"
            let currentLog = logs[id] ?? ""
            let prefix = (currentLog.isEmpty || currentLog.hasSuffix("\n")) ? "" : "\n"
            logs[id] = String((currentLog + "\(prefix)[\(Self.timeStamp())] 正在重启...\n").suffix(120000))
        } else {
            restartCooldownTimers[id]?.cancel()
            restartCooldownTimers[id] = nil
            restartCooldown.remove(id)
            restarting.remove(id)
            state[id] = "停止中"
        }
        let pid = p.processIdentifier
        guard pid > 1 else {return}
        let pgid = getpgid(pid)
        let selfPGID = getpgrp()
        if pgid > 1 && pgid != selfPGID { kill(-pgid, SIGTERM) } else { kill(pid, SIGTERM) }
        DispatchQueue.main.asyncAfter(deadline:.now()+2) {
            if self.jobs[id] === p {
                if pgid > 1 && pgid != selfPGID { kill(-pgid, SIGKILL) } else { kill(pid, SIGKILL) }
            }
        }
    }
}
struct Draft:Identifiable {
    let id = UUID()
    var project:Project
    var action:Action?
}
enum ButtonVariant {
    case filled
    case tinted
    case outlined
    case ghost
}

struct ActionStyle: ButtonStyle {
    var tone: Color = .primary
    var onFilled: Color? = nil
    var variant: ButtonVariant = .ghost
    var radius: CGFloat = 7
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        let bg: Color = {
            switch variant {
            case .filled:
                return tone
            case .tinted:
                return tone.opacity(down ? (dark ? 0.30 : 0.22) : hovering ? (dark ? 0.22 : 0.15) : (dark ? 0.15 : 0.09))
            case .outlined:
                return Color.primary.opacity(down ? (dark ? 0.16 : 0.11) : hovering ? (dark ? 0.10 : 0.06) : (dark ? 0.05 : 0.025))
            case .ghost:
                return tone.opacity(down ? (dark ? 0.20 : 0.14) : hovering ? (dark ? 0.12 : 0.08) : 0)
            }
        }()

        let stroke: Color = {
            switch variant {
            case .filled:
                return Color.white.opacity(dark ? 0.16 : 0.14)
            case .tinted:
                return tone.opacity(down ? 0.40 : hovering ? 0.34 : (dark ? 0.24 : 0.16))
            case .outlined:
                return Color.primary.opacity(down ? 0.28 : hovering ? 0.22 : (dark ? 0.16 : 0.12))
            case .ghost:
                return .clear
            }
        }()

        let pressOverlay: Color = {
            guard variant == .filled else { return .clear }
            if down { return Color.black.opacity(0.16) }
            if hovering { return Color.white.opacity(0.08) }
            return .clear
        }()

        let fg: Color = {
            switch variant {
            case .filled: return onFilled ?? tone.contrastForeground
            case .tinted, .outlined: return tone
            case .ghost: return hovering ? tone : tone.opacity(0.86)
            }
        }()

        return configuration.label
            .foregroundStyle(fg)
            .background(bg, in: shape)
            .overlay(pressOverlay, in: shape)
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .shadow(color: variant == .filled && enabled ? tone.opacity(hovering ? 0.24 : 0.14) : .clear, radius: 3, y: 1)
            .opacity(enabled ? 1 : 0.38)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: down)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .contentShape(shape)
            .onHover { inside in
                guard inside != hovering else { return }
                if inside && enabled {
                    NSCursor.pointingHand.push()
                    hovering = true
                } else if hovering {
                    NSCursor.pop()
                    hovering = false
                }
            }
            .onChange(of: enabled) { _, available in
                if !available && hovering { NSCursor.pop(); hovering = false }
            }
            .onDisappear {
                if hovering { NSCursor.pop(); hovering = false }
            }
    }
}

struct SearchField: View {
    @Binding var text: String
    var placeholder: String = "搜索项目或命令"
    @Environment(\.themeAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(focused ? accent : .secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 5))
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(Color.primary.opacity(focused ? 0.065 : 0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(focused ? accent.opacity(0.75) : Theme.surfaceBorder(colorScheme), lineWidth: focused ? 1.5 : 1)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: focused)
    }
}

enum AppIconLoader {
    static let fullIcon: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }()

    static let croppedBadge: NSImage? = {
        guard let base = fullIcon,
              let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return fullIcon
        }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let insetX = w * 0.098
        let insetY = h * 0.098
        let cropRect = CGRect(x: insetX, y: insetY, width: w - insetX * 2, height: h - insetY * 2)
        guard let cropped = cg.cropping(to: cropRect) else { return base }
        return NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
    }()

    static let menuBarIcon: NSImage? = {
        let img = NSImage(size: NSSize(width: 18, height: 18))
        var loaded = false
        for name in ["MenuBarIcon@2x", "MenuBarIcon"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let rep = NSBitmapImageRep(data: (try? Data(contentsOf: url)) ?? Data()) {
                rep.size = NSSize(width: 18, height: 18)
                img.addRepresentation(rep)
                loaded = true
            }
        }
        guard loaded else { return nil }
        img.isTemplate = true
        return img
    }()
}

struct BrandIcon: View {
    var size: CGFloat = 24
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent

    var body: some View {
        let radius = size * 0.225
        if let img = AppIconLoader.croppedBadge {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .shadow(color: Color.black.opacity(0.14), radius: 2, y: 1)
                .accessibilityHidden(true)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [accent, accent.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.fill")
                    .font(.system(size: size * 0.50, weight: .bold))
                    .foregroundStyle(onAccent)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

struct WindowModeSwitch: View {
    let isDrawer: Bool
    let onSelect: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    private func segment(_ title: String, symbol: String, selected: Bool, drawerTarget: Bool) -> some View {
        let dark = colorScheme == .dark
        return Button {
            onSelect(drawerTarget)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? (dark ? Color.white : Color.primary) : Color.secondary)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                selected ? (dark ? Color.white.opacity(0.16) : Color.white) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? (dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)) : Color.clear, lineWidth: 0.8)
            )
            .shadow(color: selected && !dark ? Color.black.opacity(0.07) : .clear, radius: 1.5, y: 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(drawerTarget ? "右侧抽屉模式" : "独立窗口模式")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        HStack(spacing: 2) {
            segment("窗口", symbol: "macwindow", selected: !isDrawer, drawerTarget: false)
            segment("抽屉", symbol: "sidebar.right", selected: isDrawer, drawerTarget: true)
        }
        .padding(2)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1)
        )
        .onHover { inside in
            guard inside != hovering else { return }
            if inside { NSCursor.pointingHand.push(); hovering = true } else { NSCursor.pop(); hovering = false }
        }
        .onDisappear {
            if hovering { NSCursor.pop(); hovering = false }
        }
    }
}

struct OnboardingView: View {
    var onOpenAIImport: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.colorScheme) private var colorScheme

    private struct FeatureCard: Identifiable {
        let id: String
        let number: String
        let icon: String
        let title: String
        let highlights: [String]
    }

    private let cards: [FeatureCard] = [
        FeatureCard(
            id: "project",
            number: "01",
            icon: "folder.badge.plus",
            title: "项目与命令管理",
            highlights: [
                "左下角「新建项目」，项目旁点 ＋ 添加命令",
                "搜索框下方支持一键全部展开 / 折叠",
                "命令支持右键快速编辑与上下排序"
            ]
        ),
        FeatureCard(
            id: "ai",
            number: "02",
            icon: "sparkles",
            title: "AI 快捷导入与热更新",
            highlights: [
                "一键复制提示词，粘贴任意 AI 返回的 JSON",
                "支持智能合并或覆盖全部（覆盖前自动备份，最多 10 份可恢复）",
                "本地 Agent 直接修改配置文件自动热重载"
            ]
        ),
        FeatureCard(
            id: "run",
            number: "03",
            icon: "play.circle.fill",
            title: "一键启停、进程检测与日志",
            highlights: [
                "支持启动、停止、防连点旋转重启与时间标记",
                "点击「进程」可一键扫描项目下进程/端口并指定关闭，异常退出后下次启动自动清理幽灵进程",
                "终端日志实时流式输出，支持一键复制与清空"
            ]
        ),
        FeatureCard(
            id: "window",
            number: "04",
            icon: "macwindow.on.rectangle",
            title: "抽屉、菜单栏与主题",
            highlights: [
                "顶部切换「窗口 / 抽屉」，抽屉失焦自动收起",
                "点击顶部状态栏图标随时启停，图钉可置顶",
                "顶部色环支持 6 套常用主题与自定义取色"
            ]
        )
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        let dark = colorScheme == .dark
        VStack(spacing: 0) {
            // Subtle tinted hero banner
            HStack(spacing: 14) {
                BrandIcon(size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("欢迎使用 QAs")
                            .font(.system(size: 18, weight: .bold))
                        Text("使用指南")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(accent.opacity(dark ? 0.22 : 0.12), in: Capsule())
                    }
                    Text("轻量、原生的 macOS 本地项目命令管理与实时日志工具")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    UserDefaults.standard.set(true, forKey: "onboardingSeen")
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 6))
                .help("关闭")
                .accessibilityLabel("关闭引导")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .background(
                LinearGradient(
                    colors: [accent.opacity(dark ? 0.15 : 0.07), accent.opacity(0.0)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(cards) { card in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 9) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(accent.opacity(dark ? 0.20 : 0.11))
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(accent.opacity(0.22), lineWidth: 1)
                                    Image(systemName: card.icon)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                .frame(width: 30, height: 30)
                                .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text("STEP \(card.number)")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(accent.opacity(0.9))
                                    Text(card.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(card.highlights, id: \.self) { item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle()
                                            .fill(accent.opacity(0.65))
                                            .frame(width: 4, height: 4)
                                            .padding(.top, 6)
                                            .accessibilityHidden(true)
                                        Text(item)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineSpacing(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
                        .background(
                            Color.primary.opacity(dark ? 0.05 : 0.025),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1)
                        )
                    }
                }

                // Local config strip
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本地配置文件（支持外部编辑热更新）")
                            .font(.system(size: 11, weight: .medium))
                        Text("~/Library/Application Support/QAs/actions.json")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([storage])
                    } label: {
                        Label("访达打开", systemImage: "folder")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 25)
                    }
                    .buttonStyle(ActionStyle(tone: .secondary, variant: .outlined, radius: 6))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(dark ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1)
                )
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 16)

            Divider()

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("随时可点击主窗口右上角「？」再次查看")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let openAI = onOpenAIImport {
                    Button {
                        UserDefaults.standard.set(true, forKey: "onboardingSeen")
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            openAI()
                        }
                    } label: {
                        Label("体验 AI 导入", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                    }
                    .buttonStyle(ActionStyle(tone: accent, variant: .tinted, radius: 7))
                }
                Button {
                    UserDefaults.standard.set(true, forKey: "onboardingSeen")
                    dismiss()
                } label: {
                    Text("开始使用")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(width: 92, height: 32)
                }
                .buttonStyle(ActionStyle(tone: accent, onFilled: onAccent, variant: .filled, radius: 7))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: 630)
        .tint(accent)
        .onDisappear {
            UserDefaults.standard.set(true, forKey: "onboardingSeen")
        }
    }
}

struct AIImportView: View {
    @ObservedObject var model: Runner
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.colorScheme) private var colorScheme
    @State private var rawJSON = ""
    @State private var replaceExisting = false
    @State private var copiedPrompt = false
    @State private var backups: [ConfigBackup] = []
    @State private var showBackups = false
    @State private var pendingRestore: ConfigBackup?
    @FocusState private var editorFocused: Bool

    private var parsedResult: Result<[Project], Error>? {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return ConfigImporter.parse(trimmed)
    }

    private var parsedProjects: [Project]? {
        if case .success(let items) = parsedResult { return items }
        return nil
    }

    private var parseErrorMessage: String? {
        if case .failure(let err) = parsedResult { return err.localizedDescription }
        return nil
    }

    var body: some View {
        let hasRunningJobs = !model.jobs.isEmpty
        let totalActions = parsedProjects?.reduce(0) { $0 + $1.actions.count } ?? 0

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(colorScheme == .dark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI 快捷导入").font(.system(size: 17, weight: .bold))
                    Text("让任意 AI 生成标准 JSON 配置，粘贴即可批量导入项目与命令")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !backups.isEmpty {
                    Button {
                        backups = BackupManager.listBackups()
                        showBackups.toggle()
                    } label: {
                        Label("恢复备份 (\(backups.count))", systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                    }
                    .buttonStyle(ActionStyle(tone: showBackups ? accent : .secondary, variant: showBackups ? .tinted : .outlined, radius: 7))
                    .help("查看并恢复覆盖前自动保存的历史备份（最多保留 10 份）")
                    .popover(isPresented: $showBackups, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("历史备份（最多保留 10 份）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Spacer()
                                Button {
                                    NSWorkspace.shared.open(BackupManager.directory)
                                } label: {
                                    Text("打开目录")
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 7)
                                        .frame(height: 22)
                                }
                                .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 5))
                            }
                            if hasRunningJobs {
                                Text("当前有任务正在运行，请先停止任务后再恢复备份")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.stop)
                            }
                            ScrollView {
                                VStack(spacing: 6) {
                                    ForEach(backups) { backup in
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(backup.formattedDate)
                                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                                Text("\(backup.projectCount) 个项目 · \(backup.actionCount) 条命令")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button {
                                                showBackups = false
                                                pendingRestore = backup
                                            } label: {
                                                Text("恢复")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .padding(.horizontal, 10)
                                                    .frame(height: 24)
                                            }
                                            .buttonStyle(ActionStyle(tone: accent, variant: .tinted, radius: 6))
                                            .disabled(hasRunningJobs)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 7)
                                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1))
                                    }
                                }
                            }
                            .frame(maxHeight: 260)
                        }
                        .padding(12)
                        .frame(width: 310)
                    }
                }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("第 1 步：复制提示词发给 AI")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("将提示词发送给 ChatGPT / Claude / DeepSeek / Cursor 等，附上项目目录或 package.json 即可。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ConfigImporter.promptTemplate, forType: .string)
                    copiedPrompt = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedPrompt = false }
                } label: {
                    Label(copiedPrompt ? "已复制提示词" : "复制提示词", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                }
                .buttonStyle(ActionStyle(tone: accent, variant: .tinted, radius: 7))
            }
            .padding(12)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("第 2 步：粘贴 AI 生成的 JSON")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            rawJSON = text
                        }
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                    }
                    .buttonStyle(ActionStyle(tone: .secondary, variant: .outlined, radius: 5))
                    if !rawJSON.isEmpty {
                        Button { rawJSON = "" } label: {
                            Text("清空")
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                        }
                        .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 5))
                    }
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $rawJSON)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .focused($editorFocused)
                        .padding(10)
                        .frame(height: 168)
                        .colorScheme(.dark)
                        .background(Theme.terminalBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    parseErrorMessage != nil ? Theme.danger.opacity(0.85) : (editorFocused ? accent : Color.white.opacity(0.10)),
                                    lineWidth: (editorFocused || parseErrorMessage != nil) ? 1.5 : 1
                                )
                        )
                    if rawJSON.isEmpty {
                        Text("支持直接粘贴含 ```json 代码块的完整回复、workspaces 对象、项目数组或单个项目 JSON")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.32))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }

                if let err = parseErrorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .accessibilityHidden(true)
                        Text(err).font(.system(size: 11.5))
                    }
                    .foregroundStyle(Theme.danger)
                    .padding(.top, 2)
                } else if let items = parsedProjects {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(accent)
                                .accessibilityHidden(true)
                            Text("解析成功：\(items.count) 个项目，共 \(totalActions) 条命令")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent)
                            Spacer()
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(items) { proj in
                                    let exists = FileManager.default.fileExists(atPath: proj.path)
                                    HStack(spacing: 6) {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(accent)
                                            .accessibilityHidden(true)
                                        Text(proj.name)
                                            .font(.system(size: 12, weight: .medium))
                                        Text("(\(proj.actions.count) 条命令)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        if !exists {
                                            Text("目录不存在")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(Theme.stop)
                                        } else {
                                            Text(proj.path)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.head)
                                                .frame(maxWidth: 210, alignment: .trailing)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 68)
                    }
                    .padding(10)
                    .background(accent.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(accent.opacity(0.24), lineWidth: 1))
                }
            }

            HStack(spacing: 8) {
                Text("导入方式")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    Button { replaceExisting = false } label: {
                        Text("智能合并（推荐）")
                            .font(.system(size: 11.5, weight: !replaceExisting ? .semibold : .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(!replaceExisting ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.white) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button { replaceExisting = true } label: {
                        Text("覆盖全部配置")
                            .font(.system(size: 11.5, weight: replaceExisting ? .semibold : .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(replaceExisting ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.white) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(hasRunningJobs)
                }
                .padding(2)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1))
                if hasRunningJobs {
                    Text("有任务运行中，仅支持合并")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if replaceExisting {
                    Text("覆盖前自动备份当前配置（最多 10 份）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            HStack(spacing: 10) {
                Text("提示：本地 AI Agent 直接写入 actions.json 也会自动热更新")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { dismiss() } label: {
                    Text("取消")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 72, height: 32)
                }
                .buttonStyle(ActionStyle(tone: .primary, variant: .outlined))
                .keyboardShortcut(.cancelAction)

                Button {
                    if let items = parsedProjects {
                        model.importProjects(items, replace: replaceExisting && !hasRunningJobs)
                        dismiss()
                    }
                } label: {
                    Label(parsedProjects != nil ? "导入 \(parsedProjects!.count) 个项目" : "确认导入", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                }
                .buttonStyle(ActionStyle(tone: accent, onFilled: onAccent, variant: .filled))
                .keyboardShortcut(.defaultAction)
                .disabled(parsedProjects == nil)
            }
        }
        .padding(22)
        .frame(width: 580)
        .tint(accent)
        .onAppear {
            backups = BackupManager.listBackups()
        }
        .alert("确定恢复该历史备份？", isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })) {
            Button("恢复", role: .destructive) {
                if let target = pendingRestore, model.restoreBackup(target) {
                    pendingRestore = nil
                    dismiss()
                }
            }
            Button("取消", role: .cancel) { pendingRestore = nil }
        } message: {
            if let b = pendingRestore {
                Text("将把当前配置恢复为 \(b.formattedDate) 的备份（\(b.projectCount) 个项目，\(b.actionCount) 条命令）。")
            }
        }
    }
}

struct StatusBadge: View {
    let text: String
    let tone: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tone).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(tone.opacity(colorScheme == .dark ? 0.18 : 0.11), in: Capsule())
        .overlay(Capsule().strokeBorder(tone.opacity(colorScheme == .dark ? 0.30 : 0.22), lineWidth: 1))
    }
}

struct ThemePopover: View {
    @ObservedObject var model: Runner
    @Environment(\.colorScheme) private var colorScheme

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let customBinding = Binding<Color>(
            get: { Color(hex: model.customHex) },
            set: { model.setCustomColor($0) }
        )
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("主题配色").font(.system(size: 13.5, weight: .semibold))
                    Text("当前：\(model.activeThemeName)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.activeHex)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ThemePreset.presets) { preset in
                    let active = model.themePreset == preset.id
                    Button {
                        model.selectPreset(preset.id)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(preset.color)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .foregroundStyle(.primary)
                                Text(preset.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(preset.color)
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 40)
                        .background(
                            active ? preset.color.opacity(colorScheme == .dark ? 0.18 : 0.10) : Color.primary.opacity(0.03),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(active ? preset.color.opacity(0.55) : Theme.surfaceBorder(colorScheme), lineWidth: active ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(ActionStyle(tone: preset.color, variant: .ghost, radius: 8))
                    .accessibilityLabel("\(preset.name)，\(preset.subtitle)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            Divider()

            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(hex: model.customHex))
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1))
                        .accessibilityHidden(true)
                    Text("自定义颜色")
                        .font(.system(size: 12.5, weight: model.themePreset == "custom" ? .semibold : .medium))
                }
                Spacer()
                ColorPicker("", selection: customBinding, supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityLabel("选择自定义主题色")
            }
            .padding(.horizontal, 9)
            .frame(height: 36)
            .background(
                model.themePreset == "custom" ? model.accent.opacity(colorScheme == .dark ? 0.18 : 0.10) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(model.themePreset == "custom" ? model.accent.opacity(0.55) : Theme.surfaceBorder(colorScheme), lineWidth: model.themePreset == "custom" ? 1.5 : 1)
            )

            if model.themePreset != ThemePreset.defaultID {
                Button {
                    model.resetTheme()
                } label: {
                    Text("恢复默认（经典蓝）")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                }
                .buttonStyle(ActionStyle(tone: .secondary, variant: .outlined, radius: 6))
            }
        }
        .padding(14)
        .frame(width: 268)
    }
}

struct Editor: View {
    @ObservedObject var model: Runner
    @State var draft: Draft
    @Environment(\.dismiss) var dismiss
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.colorScheme) private var colorScheme
    @State private var deleting = false
    @FocusState private var focus: String?

    private var existing: Bool {
        if let action = draft.action { return draft.project.actions.contains { $0.id == action.id } }
        return model.projects.contains { $0.id == draft.project.id }
    }

    private var locked: Bool {
        guard let action = draft.action else { return false }
        return model.jobs[action.id] != nil
    }

    private func field(_ title: String, _ placeholder: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: value)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focus, equals: title)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Theme.fieldBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(focus == title ? accent : Theme.surfaceBorder(colorScheme), lineWidth: focus == title ? 1.5 : 1)
                )
        }
    }

    private var commandForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                field("命令名称", "例如 dev", Binding(get: { draft.action?.name ?? "" }, set: { draft.action?.name = $0 }))
                field("工作目录", "相对项目根目录", Binding(get: { draft.action?.cwd ?? "." }, set: { draft.action?.cwd = $0 }))
            }
            field("说明", "选填", Binding(get: { draft.action?.description ?? "" }, set: { draft.action?.description = $0 }))
            VStack(alignment: .leading, spacing: 6) {
                Label("终端命令", systemImage: "terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: Binding(get: { draft.action?.command ?? "" }, set: { draft.action?.command = $0 }))
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: "script")
                    .padding(10)
                    .frame(height: 132)
                    .colorScheme(.dark)
                    .background(Theme.terminalBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(focus == "script" ? accent : Color.white.opacity(0.10), lineWidth: focus == "script" ? 1.5 : 1)
                    )
            }
        }.disabled(locked)
    }

    private var projectForm: some View {
        VStack(spacing: 14) {
            field("项目名称", "输入项目名称", $draft.project.name)
            HStack(alignment: .bottom, spacing: 8) {
                field("项目路径", "选择项目根目录", $draft.project.path)
                Button {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url {
                        draft.project.path = url.path
                        if draft.project.name.isEmpty { draft.project.name = url.lastPathComponent }
                    }
                } label: {
                    Label("选择目录", systemImage: "folder")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .buttonStyle(ActionStyle(tone: accent, variant: .tinted))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: draft.action == nil ? "folder.fill" : "terminal.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.20), lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text((existing ? "编辑" : "新建") + (draft.action == nil ? "项目" : "命令"))
                        .font(.system(size: 17, weight: .bold))
                    if draft.action != nil {
                        Text(draft.project.name).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if locked {
                    StatusBadge(text: "运行中不可编辑", tone: Theme.stop)
                }
            }
            if draft.action != nil { commandForm } else { projectForm }
            Divider()
            HStack(spacing: 10) {
                if existing {
                    Button(role: .destructive) { deleting = true } label: {
                        Label(draft.action == nil ? "删除项目" : "删除命令", systemImage: "trash")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                    }
                    .buttonStyle(ActionStyle(tone: Theme.danger, variant: .ghost))
                    .disabled(locked || (draft.action == nil && draft.project.actions.contains { model.jobs[$0.id] != nil }))
                }
                Spacer()
                Button { dismiss() } label: {
                    Text(locked ? "关闭" : "取消")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 74, height: 32)
                }
                .buttonStyle(ActionStyle(tone: .primary, variant: .outlined))
                .keyboardShortcut(.cancelAction)

                Button { commit(false) } label: {
                    Label("保存", systemImage: "checkmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(width: 88, height: 32)
                }
                .buttonStyle(ActionStyle(tone: accent, onFilled: onAccent, variant: .filled))
                .keyboardShortcut(.defaultAction)
                .disabled(invalid)
            }
        }
        .padding(22)
        .frame(width: 530)
        .tint(accent)
        .alert("确定删除该配置？", isPresented: $deleting) {
            Button("删除", role: .destructive) { commit(true) }
            Button("取消", role: .cancel) {}
        }
    }
    var invalid:Bool {
        if let a = draft.action {return a.name.isEmpty || a.command.isEmpty || model.jobs[a.id] != nil}
        return draft.project.name.isEmpty || !draft.project.path.hasPrefix("/")
    }
    func commit(_ remove:Bool){
        var list = model.projects
        var p = draft.project
        if let a = draft.action {
            if let i = p.actions.firstIndex(where:{$0.id == a.id}) {if remove {p.actions.remove(at:i)} else {p.actions[i] = a}} else {p.actions.append(a)}
            if !remove {model.selected = a.id}
        }
        if let i = list.firstIndex(where:{$0.id == p.id}) {if remove && draft.action == nil {list.remove(at:i)} else {list[i] = p}} else {list.append(p)}
        model.save(list);dismiss()
    }
}

struct CommandControls: View {
    @ObservedObject var model: Runner
    let project: Project
    let action: Action
    let showConsole: Bool
    var labeled: Bool = false
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func elapsedFull(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if days > 0 { return String(format: "%dd %02d:%02d:%02d", days, hours, minutes, secs) }
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func elapsedCompact(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days >= 100 { return "99d+" }
        if days > 0 { return "\(days)d\(hours)h" }
        if hours > 0 { return String(format: "%dh%02dm", hours, minutes) }
        return String(format: "%02d:%02d", minutes, seconds % 60)
    }

    func iconControl(_ symbol: String, _ title: String, tone: Color, variant: ButtonVariant = .tinted, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "arrow.triangle.2.circlepath" ? 13 : 11.5, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(ActionStyle(tone: tone, variant: variant, radius: 6))
        .help(title)
        .accessibilityLabel(title)
    }

    func labeledControl(_ symbol: String, _ title: String, tone: Color, onFilled: Color? = nil, variant: ButtonVariant, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 30)
        }
        .buttonStyle(ActionStyle(tone: tone, onFilled: onFilled, variant: variant, radius: 7))
        .help(title)
        .accessibilityLabel(title)
    }

    var body: some View {
        let id = action.id
        let live = model.jobs[id] != nil
        let isRestarting = model.restarting.contains(id) || model.restartCooldown.contains(id) || model.state[id] == "重启中"
        let stopping = model.state[id] == "停止中" || isRestarting
        let turns = model.restartTurns[id] ?? 0
        HStack(spacing: labeled ? 8 : 5) {
            if let start = model.startedAt[id] {
                TimelineView(.periodic(from: start, by: 1)) { tick in
                    let interval = tick.date.timeIntervalSince(start)
                    let full = Self.elapsedFull(interval)
                    Text(labeled ? full : Self.elapsedCompact(interval))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(accent.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
                        .help("已运行 \(full)")
                }
                .padding(.trailing, labeled ? 2 : 1)
            }
            if labeled {
                labeledControl(
                    live ? "stop.fill" : "play.fill",
                    live ? "停止" : "启动",
                    tone: live ? Theme.stop : accent,
                    onFilled: live ? .white : onAccent,
                    variant: .filled
                ) {
                    model.selected = id
                    if live { model.stop(id) } else { model.start(project, action) }
                }.disabled(stopping)

                Button {
                    model.selected = id
                    model.stop(id, restart: true)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .rotationEffect(.degrees(reduceMotion ? 0 : Double(turns) * 360))
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: turns)
                        Text("重启")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                }
                .buttonStyle(ActionStyle(
                    tone: isRestarting ? accent : .primary,
                    variant: isRestarting ? .tinted : .outlined,
                    radius: 7
                ))
                .help(isRestarting ? "正在重启" : "重启")
                .accessibilityLabel(isRestarting ? "正在重启" : "重启")
                .disabled(!live || stopping)
            } else {
                iconControl(live ? "stop.fill" : "play.fill", live ? "停止" : "启动", tone: live ? Theme.stop : accent) {
                    model.selected = id
                    if live { model.stop(id) } else { model.start(project, action) }
                }.disabled(stopping)

                Button {
                    model.selected = id
                    model.stop(id, restart: true)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(reduceMotion ? 0 : Double(turns) * 360))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: turns)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(ActionStyle(
                    tone: isRestarting ? accent : .primary,
                    variant: isRestarting ? .tinted : .outlined,
                    radius: 6
                ))
                .help(isRestarting ? "正在重启" : "重启")
                .accessibilityLabel(isRestarting ? "正在重启" : "重启")
                .disabled(!live || stopping)

                if showConsole {
                    iconControl("terminal", "打开控制台", tone: .secondary, variant: .outlined) {
                        desktop.openPanel(id)
                    }
                }
            }
        }.fixedSize()
    }
}

struct CommandRow: View {
    @ObservedObject var model: Runner
    let project: Project
    let action: Action
    let inMenu: Bool
    @Environment(\.themeAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let live = model.jobs[action.id] != nil
        let selected = !inMenu && model.selected == action.id
        let dark = colorScheme == .dark
        let rowBg: Color = {
            if selected { return accent.opacity(dark ? 0.20 : 0.13) }
            if inMenu && live { return accent.opacity(hovering ? (dark ? 0.18 : 0.13) : (dark ? 0.12 : 0.08)) }
            if hovering { return Color.primary.opacity(dark ? 0.08 : 0.05) }
            return .clear
        }()
        let rowBorder: Color = selected ? accent.opacity(dark ? 0.34 : 0.24) : .clear

        HStack(spacing: 6) {
            Capsule()
                .fill(accent)
                .frame(width: 3, height: 14)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
            Circle()
                .fill(live ? accent : Color.secondary.opacity(0.28))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Button {
                model.selected = action.id
            } label: {
                Text(action.name)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(action.name)
            .accessibilityLabel(action.name + (live ? "，运行中" : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            CommandControls(model: model, project: project, action: action, showConsole: inMenu)
        }
        .padding(.leading, 4)
        .padding(.trailing, 7)
        .frame(height: 34)
        .background(rowBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(rowBorder, lineWidth: 1)
        )
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovering)
    }
}

struct ProjectLabel: View {
    let name: String
    let folded: Bool
    let running: Bool
    @Environment(\.themeAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .bold))
                .rotationEffect(.degrees(folded ? 0 : 90))
                .frame(width: 12, height: 16)
                .foregroundStyle(.secondary)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: folded)
                .accessibilityHidden(true)
            Image(systemName: "folder.fill")
                .font(.system(size: 12))
                .foregroundStyle(running ? accent : Color.secondary.opacity(0.75))
                .frame(width: 15)
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if running {
                Circle().fill(accent).frame(width: 6, height: 6).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 28)
        .contentShape(Rectangle())
    }
}

struct FolderFoldBar: View {
    let projectIDs: [String]
    @Binding var collapsed: Set<String>
    let disabled: Bool

    var body: some View {
        let allIDs = Set(projectIDs)
        let activeCollapsed = collapsed.intersection(allIDs)
        let canExpand = !disabled && !activeCollapsed.isEmpty
        let canCollapse = !disabled && !allIDs.isEmpty && activeCollapsed.count < allIDs.count

        HStack(spacing: 4) {
            Text("项目 (\(projectIDs.count))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                collapsed.removeAll()
            } label: {
                Image(systemName: "rectangle.expand.vertical")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 5))
            .disabled(!canExpand)
            .help("全部展开")
            .accessibilityLabel("全部展开")

            Button {
                collapsed = allIDs
            } label: {
                Image(systemName: "rectangle.compress.vertical")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 5))
            .disabled(!canCollapse)
            .help("一键折叠")
            .accessibilityLabel("一键折叠")
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
    }
}

struct ProjectProcessesView: View {
    @ObservedObject var model: Runner
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @Environment(\.themeAccent) private var accent
    @Environment(\.themeOnAccent) private var onAccent
    @Environment(\.colorScheme) private var colorScheme
    @State private var processes: [ProjectProcess] = []
    @State private var selectedPIDs = Set<Int32>()
    @State private var scanning = false
    @State private var showAllProcesses = false

    private var managedProcesses: [ProjectProcess] {
        processes.filter { $0.kind == .managed }
    }

    private var otherProcesses: [ProjectProcess] {
        processes.filter { $0.kind != .managed }
    }

    private var visibleProcesses: [ProjectProcess] {
        showAllProcesses ? processes : managedProcesses
    }

    private var orphans: [ProjectProcess] {
        processes.filter { $0.kind == .orphan }
    }

    private var moreButtonTitle: String {
        if !orphans.isEmpty {
            return "查看更多进程（共 \(otherProcesses.count) 个，含 \(orphans.count) 个幽灵孤儿）"
        }
        return "查看更多进程（\(otherProcesses.count) 个其他进程）"
    }

    private func refresh() {
        guard !scanning else { return }
        scanning = true
        let path = project.path
        let managed: [(actionID: String, pid: Int32, pgid: Int32)] = model.jobs.compactMap { (id, proc) in
            let pid = proc.processIdentifier
            guard pid > 1 else { return nil }
            let pgid = getpgid(pid)
            return (id, pid, pgid > 1 ? pgid : pid)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ProcessScanner.scan(projectPath: path, managedJobs: managed)
            DispatchQueue.main.async {
                processes = found
                let valid = Set((showAllProcesses ? found : found.filter { $0.kind == .managed }).map(\.pid))
                selectedPIDs = selectedPIDs.intersection(valid)
                scanning = false
            }
        }
    }

    private func killItems(_ items: [ProjectProcess]) {
        guard !items.isEmpty else { return }
        var stoppedActions = Set<String>()
        var killedPGIDs = Set<Int32>()
        for item in items {
            if let actionID = item.managedActionID {
                if stoppedActions.insert(actionID).inserted {
                    model.stop(actionID)
                }
            } else {
                // If process is its own group leader, terminate its whole group cleanly; otherwise terminate that PID
                if item.pgid == item.pid && item.pgid > 1 && item.pgid != getpgrp() {
                    if killedPGIDs.insert(item.pgid).inserted {
                        JobLedger.terminateProcess(pid: item.pid, pgid: item.pgid)
                    }
                } else {
                    JobLedger.terminateProcess(pid: item.pid, pgid: -1)
                }
            }
        }
        selectedPIDs.subtract(items.map(\.pid))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            refresh()
        }
    }

    private func kindBadge(_ kind: ProjectProcess.Kind) -> some View {
        switch kind {
        case .orphan:
            return StatusBadge(text: "幽灵孤儿", tone: Theme.danger)
        case .managed:
            return StatusBadge(text: "QAs 托管", tone: accent)
        case .external:
            return StatusBadge(text: "外部进程", tone: .secondary)
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        let visible = visibleProcesses
        let selectedVisible = selectedPIDs.intersection(Set(visible.map(\.pid)))

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(dark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.22), lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("项目进程检测 · \(project.name)")
                        .font(.system(size: 16.5, weight: .bold))
                        .lineLimit(1)
                    Text(project.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if !orphans.isEmpty {
                    Button { killItems(orphans) } label: {
                        Label("清理幽灵 (\(orphans.count))", systemImage: "flame.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                    }
                    .buttonStyle(ActionStyle(tone: Theme.danger, variant: .tinted, radius: 7))
                    .help("一键关闭该项目下所有 PPID=1 的孤儿残留进程")
                }
                Button { refresh() } label: {
                    HStack(spacing: 5) {
                        if scanning {
                            ProgressView().controlSize(.mini).scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 11.5, weight: .semibold))
                        }
                        Text("刷新").font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                }
                .buttonStyle(ActionStyle(tone: .primary, variant: .outlined, radius: 7))
                .disabled(scanning)
            }

            Group {
                if scanning && processes.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在扫描目录关联进程与监听端口...")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else if visible.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(accent.opacity(0.85))
                            .accessibilityHidden(true)
                        Text(showAllProcesses ? "未检测到该目录下的运行中进程" : "当前无 QAs 托管的运行中进程")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(otherProcesses.isEmpty
                             ? "当前项目目录干净，无残留幽灵进程或占用端口的后台服务"
                             : "检测到目录下还有 \(otherProcesses.count) 个非 QAs 托管进程，可点击下方展开查看")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        if !showAllProcesses && !otherProcesses.isEmpty {
                            Button {
                                showAllProcesses = true
                            } label: {
                                Label(moreButtonTitle, systemImage: "chevron.down.circle")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .frame(height: 30)
                            }
                            .buttonStyle(ActionStyle(tone: orphans.isEmpty ? accent : Theme.danger, variant: .tinted, radius: 7))
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ScrollView {
                        VStack(spacing: 7) {
                            ForEach(visible) { item in
                                let checked = selectedVisible.contains(item.pid)
                                HStack(alignment: .center, spacing: 10) {
                                    Button {
                                        if checked { selectedPIDs.remove(item.pid) } else { selectedPIDs.insert(item.pid) }
                                    } label: {
                                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 15))
                                            .foregroundStyle(checked ? accent : .secondary)
                                            .frame(width: 22, height: 22)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(checked ? "取消选择 \(item.name)" : "选择 \(item.name)")

                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .semibold))
                                            Text("PID \(item.pid)")
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 5)
                                                .frame(height: 18)
                                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            kindBadge(item.kind)
                                            ForEach(item.ports, id: \.self) { port in
                                                Text(port)
                                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(Theme.stop)
                                                    .padding(.horizontal, 6)
                                                    .frame(height: 18)
                                                    .background(Theme.stop.opacity(dark ? 0.20 : 0.12), in: Capsule())
                                            }
                                            Spacer()
                                            Text(item.elapsed)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(item.command)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .truncationMode(.middle)
                                            .help(item.cwd.isEmpty ? item.command : "目录：\(item.cwd)\n命令：\(item.command)")
                                    }

                                    Button {
                                        killItems([item])
                                    } label: {
                                        Text("关闭")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .padding(.horizontal, 10)
                                            .frame(height: 26)
                                    }
                                    .buttonStyle(ActionStyle(tone: Theme.danger, variant: .tinted, radius: 6))
                                    .help("终止该进程 (PID \(item.pid))")
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 9)
                                .background(
                                    checked ? accent.opacity(dark ? 0.14 : 0.08) : Color.primary.opacity(dark ? 0.045 : 0.025),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(checked ? accent.opacity(0.35) : Theme.surfaceBorder(colorScheme), lineWidth: 1)
                                )
                            }

                            if !otherProcesses.isEmpty {
                                Button {
                                    showAllProcesses.toggle()
                                    if !showAllProcesses {
                                        selectedPIDs = selectedPIDs.intersection(Set(managedProcesses.map(\.pid)))
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: showAllProcesses ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 10.5, weight: .semibold))
                                        Text(showAllProcesses ? "收起其他进程，仅看 QAs 托管 (\(managedProcesses.count))" : moreButtonTitle)
                                            .font(.system(size: 12, weight: .medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                }
                                .buttonStyle(ActionStyle(
                                    tone: (!showAllProcesses && !orphans.isEmpty) ? Theme.danger : .secondary,
                                    variant: (!showAllProcesses && !orphans.isEmpty) ? .tinted : .outlined,
                                    radius: 7
                                ))
                                .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minHeight: 240, maxHeight: 340)
                }
            }

            Divider()

            HStack(spacing: 10) {
                if !visible.isEmpty {
                    let allSelected = selectedVisible.count == visible.count
                    Button {
                        if allSelected { selectedPIDs.removeAll() } else { selectedPIDs = Set(visible.map(\.pid)) }
                    } label: {
                        Text(allSelected ? "取消全选" : "全选 (\(visible.count))")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                    }
                    .buttonStyle(ActionStyle(tone: .secondary, variant: .outlined, radius: 7))
                }
                Spacer()
                if !selectedVisible.isEmpty {
                    Button {
                        let targets = visible.filter { selectedVisible.contains($0.pid) }
                        killItems(targets)
                    } label: {
                        Label("关闭已选 (\(selectedVisible.count))", systemImage: "xmark.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                    }
                    .buttonStyle(ActionStyle(tone: Theme.danger, onFilled: .white, variant: .filled, radius: 7))
                }
                Button { dismiss() } label: {
                    Text("完成")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 74, height: 30)
                }
                .buttonStyle(ActionStyle(tone: .primary, variant: .outlined, radius: 7))
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 650)
        .tint(accent)
        .onAppear { refresh() }
    }
}

struct Panel: View {
    @ObservedObject var model: Runner
    @Environment(\.colorScheme) private var colorScheme
    @State var query = ""
    @State var collapsed = Set<String>()
    @State var draft: Draft?
    @State private var showThemePicker = false
    @State private var showOnboarding = false
    @State private var showAIImport = false
    @State private var inspectingProject: Project?
    @State private var copiedLog = false
    @State private var copiedCmd = false

    func icon(_ symbol: String, _ label: String, tone: Color = .secondary, active: Bool = false, value: String? = nil, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(ActionStyle(tone: active ? model.accent : tone, variant: active ? .tinted : .ghost, radius: 6))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? "")
    }

    func row(_ p: Project, _ a: Action) -> some View {
        CommandRow(model: model, project: p, action: a, inMenu: false)
            .contextMenu {
                Button("编辑命令") { draft = Draft(project: p, action: a) }
                Divider()
                Button("上移") { move(p, a, -1) }
                Button("下移") { move(p, a, 1) }
            }
    }

    func move(_ p: Project, _ a: Action, _ step: Int) {
        var list = model.projects
        guard let i = list.firstIndex(where: { $0.id == p.id }), let j = p.actions.firstIndex(where: { $0.id == a.id }), p.actions.indices.contains(j + step) else { return }
        list[i].actions.swapAt(j, j + step)
        model.save(list)
    }

    func group(_ p: Project) -> some View {
        let visible = p.actions.filter { query.isEmpty || ($0.name + p.name + ($0.description ?? "")).localizedCaseInsensitiveContains(query) }
        let folded = query.isEmpty && collapsed.contains(p.id)
        return VStack(spacing: 2) {
            if query.isEmpty || !visible.isEmpty {
                HStack(spacing: 2) {
                    Button {
                        if !collapsed.insert(p.id).inserted { collapsed.remove(p.id) }
                    } label: {
                        ProjectLabel(name: p.name, folded: folded,
                                     running: p.actions.contains { model.jobs[$0.id] != nil })
                    }
                    .buttonStyle(ActionStyle(tone: .primary, variant: .ghost, radius: 6))
                    .disabled(!query.isEmpty)
                    .accessibilityLabel(p.name)
                    .accessibilityValue(folded ? "已折叠" : "已展开")
                    icon("cpu", "检测项目进程") { inspectingProject = p }
                    icon("gearshape", "项目设置") { draft = Draft(project: p) }
                    icon("plus", "添加命令") { collapsed.remove(p.id); draft = Draft(project: p, action: Action()) }
                }
                .padding(.top, 6)
                if !collapsed.contains(p.id) || !query.isEmpty {
                    ForEach(visible) { a in
                        row(p, a).padding(.leading, 12)
                    }
                }
            }
        }
    }

    func statusInfo(for id: String) -> (String, Color)? {
        guard let state = model.state[id], !state.isEmpty else { return nil }
        if state == "运行中" || state == "重启中" { return (state, model.accent) }
        if state == "停止中" { return (state, Theme.stop) }
        if state.hasPrefix("退出码") || state == "启动失败" { return (state, Theme.danger) }
        return (state, .secondary)
    }

    func detail(_ p: Project, _ a: Action) -> some View {
        let logText = model.logs[a.id] ?? ""
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Label(p.name, systemImage: "folder.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        if a.cwd != "." && !a.cwd.isEmpty {
                            Text("·").foregroundStyle(.tertiary)
                            Text(a.cwd)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 10) {
                        Text(a.name)
                            .font(.system(size: 20, weight: .bold))
                            .lineLimit(1)
                        if let (text, tone) = statusInfo(for: a.id) {
                            StatusBadge(text: text, tone: tone)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    Button { inspectingProject = p } label: {
                        Label("进程", systemImage: "cpu")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                    }
                    .buttonStyle(ActionStyle(tone: .secondary, variant: .outlined, radius: 7))
                    .help("检测并管理「\(p.name)」目录下的运行中进程与端口")

                    Button { draft = Draft(project: p, action: a) } label: {
                        Label("编辑命令", systemImage: "square.and.pencil")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                    }
                    .buttonStyle(ActionStyle(tone: .primary, variant: .outlined, radius: 7))
                }
            }

            if let note = a.description, !note.isEmpty {
                Text(note)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12.5))
                    .lineLimit(3)
                    .help(note)
            }

            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    Text(a.command)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 74)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(a.command, forType: .string)
                    copiedCmd = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedCmd = false }
                } label: {
                    Image(systemName: copiedCmd ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(ActionStyle(tone: copiedCmd ? model.accent : .secondary, variant: .ghost, radius: 5))
                .help("复制命令")
                .accessibilityLabel(copiedCmd ? "已复制命令" : "复制命令")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1)
            )

            HStack {
                Spacer()
                CommandControls(model: model, project: p, action: a, showConsole: false, labeled: true)
            }

            HStack(spacing: 6) {
                Label("运行日志", systemImage: "terminal")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Spacer()
                icon(copiedLog ? "checkmark" : "doc.on.doc", copiedLog ? "已复制日志" : "复制日志", tone: copiedLog ? model.accent : .secondary) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(logText, forType: .string)
                    copiedLog = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedLog = false }
                }
                icon("trash", "清空日志") { model.logs[a.id] = "" }
                    .disabled(logText.isEmpty)
            }

            ScrollViewReader { reader in
                ZStack(alignment: .topLeading) {
                    Theme.terminalBg
                    if logText.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "terminal")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.white.opacity(0.24))
                                .accessibilityHidden(true)
                            Text("暂无日志输出，点击「启动」后将在此实时显示")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            Text(logText)
                                .font(.system(size: 12, design: .monospaced))
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .foregroundStyle(Color(white: 0.92))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                            Color.clear.frame(height: 1).id("bottom")
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
                .onChange(of: model.logs[a.id]) { reader.scrollTo("bottom") }
            }
        }
        .padding(18)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    BrandIcon(size: 24)
                    Text("QAs")
                        .font(.system(size: 14, weight: .semibold))
                }
                Spacer()

                HStack(spacing: 4) {
                    Button { showThemePicker.toggle() } label: {
                        ZStack {
                            Circle()
                                .strokeBorder(model.accent.opacity(0.35), lineWidth: 1.5)
                                .frame(width: 17, height: 17)
                            Circle()
                                .fill(model.accent)
                                .frame(width: 11, height: 11)
                        }
                        .frame(width: 28, height: 28)
                    }
                    .buttonStyle(ActionStyle(tone: showThemePicker ? model.accent : .secondary, variant: showThemePicker ? .tinted : .ghost, radius: 6))
                    .help("主题配色（当前：\(model.activeThemeName)）")
                    .accessibilityLabel("主题配色")
                    .accessibilityValue(model.activeThemeName)
                    .popover(isPresented: $showThemePicker, arrowEdge: .bottom) {
                        ThemePopover(model: model)
                    }

                    Button { showOnboarding = true } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(ActionStyle(tone: .secondary, variant: .ghost, radius: 6))
                    .help("新手引导教程")
                    .accessibilityLabel("新手引导教程")
                }

                Divider()
                    .frame(height: 16)
                    .padding(.horizontal, 2)

                HStack(spacing: 6) {
                    Button {
                        model.pinned.toggle()
                        desktop.applyLevel()
                    } label: {
                        Image(systemName: model.pinned ? "pin.fill" : "pin")
                            .font(.system(size: 12.5, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(ActionStyle(tone: model.pinned ? model.accent : .secondary, variant: model.pinned ? .tinted : .outlined, radius: 7))
                    .help(model.pinned ? "已置顶（点击取消置顶）" : "置顶并保持展开")
                    .accessibilityLabel("置顶并保持展开")
                    .accessibilityValue(model.pinned ? "已置顶" : "未置顶")

                    WindowModeSwitch(isDrawer: model.drawer) { target in
                        desktop.switchMode(to: target)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 6) {
                    SearchField(text: $query)
                    if !model.projects.isEmpty {
                        FolderFoldBar(
                            projectIDs: model.projects.map(\.id),
                            collapsed: $collapsed,
                            disabled: !query.isEmpty
                        )
                    }
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(model.projects) { p in group(p) }
                        }
                        .padding(.bottom, 6)
                    }
                    Divider()
                    HStack(spacing: 6) {
                        Button { draft = Draft(project: Project()) } label: {
                            Label("新建项目", systemImage: "folder.badge.plus")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                        }
                        .buttonStyle(ActionStyle(tone: model.accent, variant: .tinted, radius: 7))

                        Button { showAIImport = true } label: {
                            Label("AI 导入", systemImage: "sparkles")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                        }
                        .buttonStyle(ActionStyle(tone: .primary, variant: .outlined, radius: 7))
                        .help("复制提示词让 AI 生成 JSON 并一键导入")
                        .accessibilityLabel("AI 快捷导入")
                    }
                }
                .padding(10)
                .frame(width: model.drawer ? 264 : 296)
                .background(.thinMaterial)
                Divider()
                if let (p, a) = model.current {
                    detail(p, a).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "terminal")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text("未选择命令")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("在左侧项目旁点击 ＋ 添加新命令，或点击已有命令查看详情")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .environment(\.themeAccent, model.accent)
        .environment(\.themeOnAccent, model.onAccent)
        .tint(model.accent)
        .onAppear {
            collapsed = model.defaultCollapsedProjects
            if !UserDefaults.standard.bool(forKey: "onboardingSeen") {
                showOnboarding = true
            }
        }
        .onChange(of: model.panelSession) {
            query = ""
            collapsed = model.defaultCollapsedProjects
        }
        .onChange(of: model.selected) {
            if let (project, _) = model.current {
                collapsed.remove(project.id)
            }
        }
        .sheet(item: $draft) {
            Editor(model: model, draft: $0)
                .environment(\.themeAccent, model.accent)
                .environment(\.themeOnAccent, model.onAccent)
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(onOpenAIImport: { showAIImport = true })
                .environment(\.themeAccent, model.accent)
                .environment(\.themeOnAccent, model.onAccent)
        }
        .sheet(isPresented: $showAIImport) {
            AIImportView(model: model)
                .environment(\.themeAccent, model.accent)
                .environment(\.themeOnAccent, model.onAccent)
        }
        .sheet(item: $inspectingProject) { proj in
            ProjectProcessesView(model: model, project: proj)
                .environment(\.themeAccent, model.accent)
                .environment(\.themeOnAccent, model.onAccent)
        }
        .alert("配置读写失败", isPresented: Binding(get: { !model.error.isEmpty }, set: { _ in model.error = "" })) {
            Button("好") {}
        } message: { Text(model.error) }
    }
}

struct QuickMenu: View {
    @ObservedObject var model: Runner
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""
    let maximumHeight: CGFloat
    @State private var collapsed: Set<String>

    init(model: Runner, maximumHeight: CGFloat) {
        self.model = model
        self.maximumHeight = maximumHeight
        _collapsed = State(initialValue: model.idleProjects)
    }

    private var menuHeight: CGFloat {
        if !query.isEmpty { return maximumHeight }
        let rows = model.projects.reduce(0) { count, project in
            count + (collapsed.contains(project.id) ? 0 : project.actions.count)
        }
        let headerExtra: CGFloat = model.projects.isEmpty ? 0 : 28
        return min(maximumHeight, 152 + headerExtra + CGFloat(model.projects.count * 32 + rows * 36))
    }

    var body: some View {
        let runningCount = model.jobs.count
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                BrandIcon(size: 22)
                Text("QAs")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if runningCount > 0 {
                    StatusBadge(text: "\(runningCount) 运行中", tone: model.accent)
                }
            }
            SearchField(text: $query)
            if !model.projects.isEmpty {
                FolderFoldBar(
                    projectIDs: model.projects.filter { !$0.actions.isEmpty }.map(\.id),
                    collapsed: $collapsed,
                    disabled: !query.isEmpty
                )
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(model.projects) { project in
                        let actions = project.actions.filter { query.isEmpty || (project.name + " " + $0.name).localizedCaseInsensitiveContains(query) }
                        if !actions.isEmpty {
                            let folded = query.isEmpty && collapsed.contains(project.id)
                            Button {
                                if !collapsed.insert(project.id).inserted { collapsed.remove(project.id) }
                            } label: {
                                HStack(spacing: 6) {
                                    ProjectLabel(name: project.name, folded: folded,
                                                 running: project.actions.contains { model.jobs[$0.id] != nil })
                                    Text(String(actions.count))
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .frame(height: 18)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .padding(.trailing, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(ActionStyle(tone: .primary, variant: .ghost, radius: 6))
                            .disabled(!query.isEmpty)
                            .accessibilityLabel("\(project.name)，\(actions.count) 个命令")
                            .accessibilityValue(folded ? "已折叠" : "已展开")
                            if !folded {
                                ForEach(actions) { action in
                                    CommandRow(model: model, project: project, action: action, inMenu: true)
                                        .padding(.leading, 14)
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button { desktop.openPanel(model.selected) } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                }
                .buttonStyle(ActionStyle(tone: model.accent, variant: .tinted, radius: 7))
            }
        }
        .padding(14)
        .frame(width: 406, height: menuHeight)
        .background(colorScheme == .dark ? Color(red: 0.12, green: 0.13, blue: 0.16) : Color(red: 0.99, green: 0.99, blue: 1.0))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.surfaceBorder(colorScheme), lineWidth: 1)
        )
        .environment(\.themeAccent, model.accent)
        .environment(\.themeOnAccent, model.onAccent)
        .tint(model.accent)
        .onChange(of: menuHeight) { _, height in desktop.resizeMenu(height) }
    }
}

final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

class Desktop:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let model = Runner()
    var window:NSWindow!
    var status:NSStatusItem!
    let quickMenu = MenuPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    var menuTop: CGFloat = 0

    func resizeMenu(_ height: CGFloat) {
        var frame = quickMenu.frame
        frame.size.height = height
        frame.origin.y = menuTop - height
        quickMenu.setFrame(frame, display: true)
    }

    @objc func toggleMenu() {
        if quickMenu.isVisible {
            quickMenu.orderOut(nil)
            return
        }
        guard let button = status.button, let bar = button.window, let screen = bar.screen else { return }
        let anchor = bar.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        menuTop = min(visible.maxY, anchor.minY) - 8
        let limit = min(610, menuTop - visible.minY - 8)
        let view = NSHostingView(rootView: QuickMenu(model: model, maximumHeight: limit))
        let size = view.fittingSize
        let x = min(max(visible.minX + 8, anchor.midX - size.width / 2), visible.maxX - size.width - 8)
        quickMenu.contentView = view
        quickMenu.setFrame(NSRect(x: x, y: menuTop - size.height, width: size.width, height: size.height), display: true)
        quickMenu.makeKeyAndOrderFront(nil)
    }

    func openPanel(_ id: String) {
        quickMenu.orderOut(nil)
        model.selected = id
        show()
    }
    var hotkey:EventHotKeyRef?
    var signalSources: [DispatchSourceSignal] = []
    var edgeTicks = 0
    var oldFrame = NSRect.zero
    var lastDrawerClosedAt: Date = .distantPast
    func applicationDidFinishLaunching(_ notification:Notification){
        if let icon = AppIconLoader.fullIcon {
            NSApp.applicationIconImage = icon
        }
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:660),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.title = "QAs"
        window.delegate = self
        window.contentView = NSHostingView(rootView:Panel(model:model))
        window.minSize = NSSize(width:590,height:440)
        window.center()
        oldFrame = window.frame
        let main = NSMenu()
        NSApp.mainMenu = main
        let app = NSMenu()
        main.addItem(withTitle:"QAs",action:nil,keyEquivalent:"").submenu = app
        app.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"退出 QAs",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenu(title:"编辑")
        main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu = edit
        for (name,action,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image = AppIconLoader.menuBarIcon ?? NSImage(systemSymbolName:"bolt.fill",accessibilityDescription:"QAs")
        status.button?.image?.accessibilityDescription = "QAs"
        status.button?.target = self
        status.button?.action = #selector(toggleMenu)
        status.button?.toolTip = "QAs"
        quickMenu.level = .popUpMenu
        quickMenu.isOpaque = false
        quickMenu.backgroundColor = .clear
        quickMenu.hasShadow = true
        quickMenu.isReleasedWhenClosed = false
        quickMenu.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if !UserDefaults.standard.bool(forKey: "menuModeInstalled") {
            model.drawer = false
            UserDefaults.standard.set(false, forKey: "drawer")
            UserDefaults.standard.set(true, forKey: "menuModeInstalled")
        }
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{_,_,_ in desktop.toggle();return noErr},1,&spec,nil,nil)
        let id = EventHotKeyID(signature:0x51414354,id:1)
        if RegisterEventHotKey(UInt32(kVK_Space),UInt32(optionKey),id,GetApplicationEventTarget(),0,&hotkey) != noErr {
            model.shortcut = RegisterEventHotKey(UInt32(kVK_ANSI_Q),UInt32(controlKey|optionKey),id,GetApplicationEventTarget(),0,&hotkey) == noErr ? "⌃⌥ Q" : ""
        }
        Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){_ in desktop.hover()}
        if CommandLine.arguments.contains("--menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.status.button?.performClick(nil) }
        } else { show() }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.model.terminateAllJobs()
                NSApp.terminate(nil)
            }
            src.resume()
            signalSources.append(src)
        }
    }
    func applyLevel(){window.level = model.drawer || model.pinned ? .floating : .normal}
    func switchMode(to drawerMode: Bool) {
        guard drawerMode != model.drawer else { return }
        if drawerMode {
            oldFrame = window.frame
        }
        model.drawer = drawerMode
        UserDefaults.standard.set(drawerMode, forKey: "drawer")
        applyLevel()
        if drawerMode {
            if let frame = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
                window.setFrame(NSRect(x: frame.maxX - 640, y: frame.minY + 5, width: 640, height: frame.height - 10), display: true, animate: false)
            }
        } else {
            window.setFrame(oldFrame, display: true, animate: false)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func show(_ focus:Bool = true){
        if !window.isVisible || window.isMiniaturized { model.panelSession += 1 }
        edgeTicks = 0
        applyLevel()
        if model.drawer,let frame = (NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main)?.visibleFrame {
            window.setFrame(NSRect(x:frame.maxX-640,y:frame.minY+5,width:640,height:frame.height-10),display:true,animate:false)
        }
        if window.isMiniaturized {window.deminiaturize(nil)}
        if focus {NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)} else {window.orderFrontRegardless()}
    }
    @objc func toggle(){
        if window.isVisible && !window.isMiniaturized && (model.drawer || NSApp.isActive) {
            if model.drawer { lastDrawerClosedAt = Date() }
            window.orderOut(nil)
        } else { show() }
    }
    func scheduleDrawerAutoClose() {
        guard model.drawer, !model.pinned, window.isVisible else { return }
        DispatchQueue.main.async {
            guard self.model.drawer, !self.model.pinned, self.window.isVisible else { return }
            guard self.window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            if let children = self.window.childWindows, children.contains(where: { $0.isVisible }) { return }
            if NSApp.isActive && (self.window.isKeyWindow || NSColorPanel.shared.isVisible) { return }
            self.lastDrawerClosedAt = Date()
            self.window.orderOut(nil)
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        scheduleDrawerAutoClose()
    }
    func applicationDidResignActive(_ notification: Notification) {
        scheduleDrawerAutoClose()
    }
    func hover(){
        guard !quickMenu.isVisible, model.drawer, !window.isVisible,
              window.attachedSheet == nil, NSApp.modalWindow == nil,
              NSEvent.pressedMouseButtons == 0,
              Date().timeIntervalSince(lastDrawerClosedAt) > 0.6 else {
            edgeTicks = 0
            return
        }
        let point = NSEvent.mouseLocation
        let edge = NSScreen.screens.contains { abs($0.frame.maxX - point.x) < 4 && abs($0.frame.midY - point.y) < 160 }
        edgeTicks = edge ? edgeTicks + 1 : 0
        if edgeTicks == 2 {
            edgeTicks = 0
            show(true)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationWillTerminate(_ notification:Notification){
        model.terminateAllJobs()
    }
}
let application = NSApplication.shared
let desktop = Desktop()
if testing {
    let model = desktop.model
    print(model.projects.count,model.projects.flatMap(\.actions).count)
    let project = Project(name:"check",path:"/tmp")
    let action = Action(command:"echo 测试; pwd; sleep 8")
    model.start(project,action)
    RunLoop.current.run(until:Date().addingTimeInterval(0.7))
    print(model.logs[action.id] ?? "empty")
    guard model.logs[action.id]?.contains("测试") == true else {exit(1)}
    model.stop(action.id,restart:true)
    RunLoop.current.run(until:Date().addingTimeInterval(1))
    guard model.state[action.id] == "运行中" && !model.restarting.contains(action.id) else {exit(2)}
    model.stop(action.id)
    RunLoop.current.run(until:Date().addingTimeInterval(1))
    print(model.state[action.id] ?? "empty")
    exit(model.jobs.isEmpty ? 0 : 3)
}
application.setActivationPolicy(.regular)
application.delegate = desktop
application.run()
