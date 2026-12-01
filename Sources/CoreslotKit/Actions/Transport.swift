import Foundation

/// Where a coreslot command runs: the `coreslot` the app resolved, or `coreslot` on a host over
/// `ssh`, the host as the person typed it in Settings.
package enum Transport: Sendable {
    case local(URL)
    case ssh(host: String, ssh: URL = URL(filePath: "/usr/bin/ssh"))
}

/// How a coreslot action ended. A line is coreslot's or `ssh`'s first, raw: shown through `SafeText`.
package enum ActionOutcome: Sendable, Equatable {
    case done
    /// Exit 75: the hold or ticket is gone, or coreslot refused for a reason its line gives.
    case refused(String)
    /// Exit 64 or 70: a command or flag that coreslot does not know.
    case tooOld(String)
    /// `ssh` could not connect: nothing was run.
    case unreachable(String)
    /// The host asks for a password or knows no host key, which `BatchMode` does not answer.
    case authNeeded
    /// Exit 127: no `coreslot` on the host's `PATH`, or no file at the local path.
    case notFound
    /// The deadline passed, or `ssh` died after it may have sent the command: it may have run.
    case noAnswer
}

/// Runs `action` and says how it ended: locally the binary with the arguments as an array and a
/// 10 s deadline; over `ssh` one call with a 20 s deadline. It never retries.
package func perform(_ action: CoreslotAction, via t: Transport, runner: Runner) async -> ActionOutcome {
    guard let r = await run(action.argv, via: t, runner: runner, local: .seconds(10), remote: .seconds(20)) else {
        return .refused("the app refused an argument")
    }
    return classify(r, overSSH: t.isSSH)
}

/// What a host's `coreslot status --json` says, or why nothing came back.
package enum HostStatus: Sendable, Equatable {
    /// A document whatever the exit code, as `interpret` takes one; or what printing nothing means.
    case reading(StatusReading)
    case failed(ActionOutcome)
}

/// `coreslot status --json` through `t`, 15 s over `ssh` and 5 s here.
package func readStatus(via t: Transport, runner: Runner) async -> HostStatus {
    guard let r = await run(["status", "--json"], via: t, runner: runner, local: .seconds(5), remote: .seconds(15)) else {
        return .failed(.refused("the app refused an argument"))
    }
    let printed = r.stdout.contains { ![0x20, 0x0a, 0x0d, 0x09].contains($0) }
    guard !r.timedOut, let code = r.exitCode, printed || code == 0 || code == 3 else { return .failed(classify(r, overSSH: t.isSSH)) }
    return .reading(interpret(r, tooOld: false))
}

extension Transport {
    var isSSH: Bool { if case .ssh = self { true } else { false } }
}

/// The `ssh` options: no prompt, a 5 s connect timeout, and a dead connection noticed in 10 s.
let sshOptions = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2"]

/// The `PATH` every remote command starts with, so a Homebrew or `~/.local/bin` coreslot is found.
let remotePath = #"PATH="$PATH:/opt/homebrew/bin:$HOME/.local/bin"; coreslot"#

private func run(_ argv: [String], via t: Transport, runner: Runner, local: Duration, remote: Duration) async -> RunResult? {
    switch t {
    case .local(let exe): return await runner.run(exe, argv, environment: nil, timeout: local)
    case .ssh(let host, let ssh):
        guard let args = sshArguments(host: host, argv: argv) else { return nil }
        return await runner.run(ssh, args, environment: nil, timeout: remote)
    }
}

/// The `ssh` arguments for `coreslot <argv>` on `host`: the remote side is a shell string, so each
/// element must match `^[A-Za-z0-9:-]+$`, and nil, before anything starts, when one does not.
///
/// Adversary and anchor: the adversary is text from a status document (a label is any bytes any
/// job chose) reaching a remote shell; the anchor is the app's own check of each argument against
/// the id grammar, which no document moves. The host itself is the person's setting and `ssh`'s
/// known hosts. `CoreslotAction` builds every argument from a fixed word, a `CoreslotID` or a
/// size it formats; this check is the last one before the string is joined. The host goes after
/// `--`, which ends `ssh`'s options, so a host typed as an option is taken as a host name, and
/// `ssh` itself refuses it; the app refuses no host.
func sshArguments(host: String, argv: [String]) -> [String]? {
    let allowed = { (b: UInt8) in (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 0x3A || b == 0x2D }
    guard argv.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy(allowed) }) else { return nil }
    return sshOptions + ["--", host, ([remotePath] + argv).joined(separator: " ")]
}

/// `ssh`'s own lines when it could not connect: nothing was sent.
let connectErrors = ["Could not resolve", "Connection refused", "Connection timed out", "No route to host", "Operation timed out", "hostname contains invalid characters"]
/// `ssh`'s lines when the host wants a password or an unknown host key accepted.
let authErrors = ["Permission denied", "Host key verification failed"]

/// The exit status and stderr in the app's terms. 255 is `ssh`'s own failure only over `ssh`.
func classify(_ r: RunResult, overSSH: Bool) -> ActionOutcome {
    if r.timedOut { return .noAnswer }
    let lines = String(decoding: r.stderr, as: UTF8.self).split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    let first = lines.first ?? ""
    switch r.exitCode {
    case nil: return overSSH ? .unreachable("ssh could not be started") : .notFound
    case 0: return .done
    case 75: return .refused(first)
    case 64, 70: return .tooOld(first)
    case 127: return .notFound
    case 255 where overSSH:
        if let line = lines.first(where: { l in connectErrors.contains { l.contains($0) } }) { return .unreachable(line) }
        return lines.contains { l in authErrors.contains { l.contains($0) } } ? .authNeeded : .noAnswer
    case let code?: return .refused(first.isEmpty ? "exit status \(code)" : first)
    }
}
