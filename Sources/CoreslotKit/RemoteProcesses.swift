import Foundation

/// Another machine's processes as `ps` prints them over `ssh`, for its outside list. `ps` gives
/// what is in RAM (`rss`) and nothing else: no footprint, no compressed memory, no coalition. On
/// macOS an app is the outermost `.app` bundle under an `Applications` folder on a process's path,
/// with every process under that bundle; a bundle elsewhere (a system service's) is no app.
/// Without bundles (Linux) there are no app rows, and the person's processes are one row by name.
package struct RemoteProcesses: ProcessTable {
    /// The person's uid there, from `id -u`.
    package let uid: UInt32
    package let entries: [ProcessEntry]
    /// One per bundle with a process of the person's: its outermost process, named after the bundle.
    package let apps: [RemoteApp]

    /// The remote command: the uid, then the table. Fixed text, so nothing a document holds reaches
    /// the remote shell; the host goes after `--`, as for every `ssh` the app runs.
    package static let command = "id -u; ps ax -o pid=,ppid=,uid=,rss=,comm="

    package func list() -> [ProcessEntry]? { entries }

    /// Nil when the first line is not a uid. A line that does not parse is skipped.
    package init?(_ text: String) {
        var lines = text.split(whereSeparator: \.isNewline)[...]
        guard let first = lines.popFirst(), let uid = UInt32(first.trimmingCharacters(in: .whitespaces)) else { return nil }
        var (ids, entries, bundleOf) = ([String: UInt64](), [ProcessEntry](), [Int32: String]())
        for line in lines {
            var rest = Substring(line)
            let field = { () -> Substring? in
                rest = rest.drop { $0 == " " }
                guard let end = rest.firstIndex(of: " ") else { return nil }
                defer { rest = rest[end...] }
                return rest[..<end]
            }
            guard let pid = field().flatMap({ Int32($0) }), let ppid = field().flatMap({ Int32($0) }), let u = field().flatMap({ UInt32($0) }),
                  let kib = field().flatMap({ Int64($0) }) else { continue }
            let path = String(rest.drop { $0 == " " })
            guard !path.isEmpty else { continue }
            let bundle = Self.bundle(path)
            let coalition = bundle.map { b in
                if let id = ids[b] { return id }
                ids[b] = UInt64(ids.count + 1)
                return UInt64(ids.count)
            }
            if let bundle { bundleOf[pid] = bundle }
            let name = bundle.map { URL(filePath: $0).deletingPathExtension().lastPathComponent } ?? URL(filePath: path).lastPathComponent
            entries.append(ProcessEntry(pid: pid, ppid: ppid, uid: u, name: name, coalition: coalition, footprint: kib << 10, resident: kib << 10))
        }
        // A process outside any bundle is in its nearest bundled ancestor's group, as a shell
        // started by Terminal is in Terminal's coalition here.
        let byPID = Dictionary(entries.map { ($0.pid, $0) }) { a, _ in a }
        entries = entries.map { p in
            guard p.coalition == nil else { return p }
            var (at, seen) = (byPID[p.ppid], 0)
            while let a = at, a.coalition == nil, a.pid > 1, seen < 64 { (at, seen) = (byPID[a.ppid], seen + 1) }
            guard let c = at?.coalition else { return p }
            return ProcessEntry(pid: p.pid, ppid: p.ppid, uid: p.uid, name: p.name, coalition: c, footprint: p.footprint, resident: p.resident)
        }
        // A bundle's app is its process whose parent is outside the bundle, the lowest pid first.
        var apps: [String: RemoteApp] = [:]
        for p in entries.sorted(by: { $0.pid < $1.pid }) where p.uid == uid {
            guard let b = bundleOf[p.pid], apps[b] == nil, bundleOf[p.ppid] != b else { continue }
            apps[b] = RemoteApp(pid: p.pid, name: p.name)
        }
        (self.uid, self.entries, self.apps) = (uid, entries, apps.values.sorted { $0.processIdentifier < $1.processIdentifier })
    }

    /// The path up to the first `.app` under a folder named `Applications` (`Utilities` in it too), or nil.
    static func bundle(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let i = parts.indices.first(where: { parts[$0].hasSuffix(".app") && parts[..<$0].contains("Applications") }) else { return nil }
        return parts[...i].joined(separator: "/")
    }
}

/// An app on another machine, as `RemoteProcesses` finds it: it is never quit from here.
package final class RemoteApp: RunningApp, @unchecked Sendable {
    package let processIdentifier: pid_t
    package let localizedName: String?
    package var bundleIdentifier: String? { nil }
    package var isRegular: Bool { true }
    package var isTerminated: Bool { false }

    init(pid: pid_t, name: String) { (processIdentifier, localizedName) = (pid, name) }

    package func terminate() -> Bool { false }
    package func forceTerminate() -> Bool { false }
}

/// Another machine's outside list: its `ps` over `ssh` (15 s), scanned against its document's
/// jobs; nil when the read or its first line failed.
package func readOutside(host: String, ssh: URL, runner: Runner, holds: [StatusDocument.Hold], tickets: [StatusDocument.Ticket]) async -> OutsideList? {
    let r = await runner.run(ssh, sshOptions + ["--", host, RemoteProcesses.command], environment: nil, timeout: .seconds(15))
    guard r.exitCode == 0, !r.timedOut, let table = RemoteProcesses(String(decoding: r.stdout, as: UTF8.self)) else { return nil }
    return OutsideScan(table: table, apps: { table.apps }, uid: table.uid, me: -1).scan(holds: holds, tickets: tickets, dockerVMPresent: false, readsMemory: false)
}
