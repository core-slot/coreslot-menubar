import Darwin
import Foundation
import Synchronization
import Testing
@testable import CoreslotKit

@Suite struct VersionTests {
    // Mutation: do not trim the line, so its newline stays; red.
    @Test func aReleaseLineParses() throws {
        let v = try #require(Version.parse(versionLine: "coreslot 0.8.0 (protocol formats: 2)\n"))
        #expect(v == Version(0, 8, 0) && !v.isDevelopment)
    }

    // Mutation: drop the 0.0.0 rule in Version.init; red.
    @Test func aBuildFromACheckoutIsDevelopment() throws {
        #expect(try #require(Version.parse(versionLine: "coreslot 0.0.0-dev (protocol formats: 2)")).isDevelopment)
    }

    // coreslot's contract (https://github.com/core-slot/coreslot/blob/v0.8.0/docs/compatibility.md, "Supported"): `(protocol formats: <list>)`;
    // its own test (https://github.com/core-slot/coreslot/blob/v0.8.0/cmd/coreslot/commands_test.go,
    // `versionLine`) pins the list as `[0-9, ]+`. Mutation: split the whole line on spaces (drop
    // `maxSplits: 4`), so a list with spaces is more than five words; red. Mutation: require a
    // number between each two commas (the grammar before); `2,`, `2,, 3` and `2 3` do not parse, red.
    @Test(arguments: ["coreslot 0.9.0 (protocol formats: 2, 3)", "coreslot 0.9.0 (protocol formats: 2,3)",
                      "coreslot 0.9.0 (protocol formats: 2, 3, 4)\n", "coreslot 0.9.0 (protocol formats: 2,)",
                      "coreslot 0.9.0 (protocol formats: 2,, 3)", "coreslot 0.9.0 (protocol formats: 2 3)",
                      "coreslot 0.9.0 (protocol formats:  2)"])
    func aLineListingSeveralFormatsParses(_ line: String) {
        #expect(Version.parse(versionLine: line) == Version(0, 9, 0))
    }

    // Mutation: drop the check that the list is digits, commas and spaces; the lines with `x`, `-`
    // and a full-width digit parse, red. Mutation: drop the check for a digit; `, ` parses, red.
    // Mutation: drop `w.count == 5`; the line cut after `formats:` traps on `w[4]`, red (crash).
    @Test(arguments: ["", "coreslot", "coreslot 0.8 (protocol formats: 2)", "coreslot 0.8.0 (protocol formats:",
                      "coreslot 0.8.0 (protocol formats: )", "coreslot 0.8.0 (protocol formats: x)",
                      "coreslot 0.8.0 (protocol formats: 2, x)", "coreslot 0.8.0 (protocol formats: , )",
                      "coreslot 0.8.0 (protocol formats: -2)", "coreslot 0.8.0 (protocol formats: \u{FF12})",
                      "coreslot 0.8.0 (protocol formats: 2, 3", "other 0.8.0 (protocol formats: 2)"])
    func anythingElseDoesNot(_ line: String) {
        #expect(Version.parse(versionLine: line) == nil)
    }

    // Mutation: order by `description`, as text; 0.10.0 sorts before 0.9.9, red.
    @Test func versionsOrderByNumber() {
        #expect(Version(0, 7, 0) < .minimum && !(Version(0, 8, 0) < .minimum) && Version(0, 10, 0) > Version(0, 9, 9))
    }
}

@Suite struct LocateTests {
    // Mutation: refuse a symlink in isExecutableFile (lstat instead of stat); red.
    @Test func aSymlinkToAnExecutableIsFoundPastANonExecutableFile() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "first"), second = root.appending(path: "second")
        let real = root.appending(path: "real")
        for d in [first, second, real] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try write(first.appending(path: "coreslot"), mode: 0o644)
        try write(real.appending(path: "coreslot-0.8.0"), mode: 0o755)
        try FileManager.default.createSymbolicLink(
            at: second.appending(path: "coreslot"), withDestinationURL: real.appending(path: "coreslot-0.8.0"))

        let found = Locate.find(override: nil, directories: [first], path: "relative/bin::\(second.path)")
        #expect(found?.path == second.appending(path: "coreslot").path)
    }

    // Mutation: drop the regular-file check; a directory named coreslot is returned, red.
    @Test func theOverrideComesFirstAndADirectoryIsNoBinary() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "bin"), other = root.appending(path: "other")
        try FileManager.default.createDirectory(at: dir.appending(path: "coreslot"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try write(other.appending(path: "coreslot"), mode: 0o755)
        let pick = root.appending(path: "mine")
        try write(pick, mode: 0o755)

        #expect(Locate.find(override: pick, directories: [dir, other], path: nil)?.path == pick.path)
        #expect(Locate.find(override: nil, directories: [dir, other], path: nil)?.path
            == other.appending(path: "coreslot").path)
        #expect(Locate.find(override: nil, directories: [dir], path: nil) == nil)
    }

    // Mutation: take the home from `$HOME`; it is not `/elsewhere`, red. Mutation: take an empty
    // override as one; `config.toml` in no directory, red.
    @Test func theConfigurationFileFollowsCoreslotsRule() throws {
        let home = String(cString: try #require(getpwuid(getuid())).pointee.pw_dir) + "/.config/coreslot/config.toml"
        #expect(Locate.configFile(environment: ["CORESLOT_STATE_DIR": "/s/", "HOME": "/elsewhere"]) == "/s/config.toml")
        #expect(Locate.configFile(environment: ["HOME": "/elsewhere"]) == home && Locate.configFile(environment: ["CORESLOT_STATE_DIR": ""]) == home)
    }

    private func write(_ url: URL, mode: Int) throws {
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }
}

@Suite struct ProbeTests {
    // Mutation: parse as before this fix, the slice from the prefix to " (protocol formats: "; the
    // line with no version builds a reversed range and traps, red (crash).
    @Test(arguments: [
        ("coreslot 0.8.1 (protocol formats: 2)", Version(0, 8, 1)), ("coreslot (protocol formats: 2)", nil), ("", nil),
    ] as [(String, Version?)])
    func aBinaryIsWhatItsVersionLineSays(_ line: String, _ want: Version?) async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let exe = root.appending(path: "coreslot")
        try Data(("#!/bin/sh\n" + (line.isEmpty ? "" : "echo '\(line)'\n")).utf8).write(to: exe) // "": prints nothing
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        #expect(await CoreslotBinary.probe(exe)?.version == want)
    }
}

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "coreslot-menubar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct RunnerTests {
    // Mutation: send no SIGTERM; sleep then dies of SIGKILL, so the exit code is 137, not 143, red.
    // Mutation: send no SIGKILL; the case that ignores SIGTERM runs its 30 s, past the 6 s bound, red.
    // Mutation: wait for the pipe's EOF however long (drop the give-up); the leftover sleep, which
    // prints its pid and holds the pipe, keeps the third case 12 s, past the 6 s bound, red.
    // Mutation: give up only on a child that was signalled (the rule before this one); the child
    // that exits at once leaves its sleep holding the pipe for 8 s, past the 6 s bound, red.
    // The bound is loose on purpose: a loaded runner must not turn it red, only a real wait.
    @Test(arguments: [
        (["/bin/sleep", "30"], true, 6000, Int32?.some(143)),
        (["/bin/sh", "-c", "trap '' TERM; exec /bin/sleep 30"], true, 6000, Int32?.some(137)),
        (["/bin/sh", "-c", "/bin/sleep 12 & echo $!; exec /bin/sleep 30"], true, 6000, Int32?.none),
        (["/bin/sh", "-c", "/bin/sleep 8 & echo $!; exit 0"], false, 6000, Int32?.none),
    ])
    func aTimeoutEndsTheRunAndReapsTheChild(_ command: [String], timedOut: Bool, withinMS: Int, exitCode: Int32?) async throws {
        let pid = Mutex<pid_t>(0)
        let clock = ContinuousClock()
        let started = clock.now
        let r = await Runner.spawn(URL(filePath: command[0]), Array(command.dropFirst()), nil, .seconds(1)) { p in
            pid.withLock { $0 = p }
        }
        let took = clock.now - started
        if let leftover = pid_t(String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) {
            kill(leftover, SIGKILL)
        }
        #expect(r.timedOut == timedOut)
        #expect(took < .milliseconds(withinMS), "took \(took)")
        if let exitCode { #expect(r.exitCode == exitCode) }
        let child = pid.withLock { $0 }
        #expect(child > 0)
        // No process left at that pid, not even a zombie: kill(2) finds a zombie.
        // Mutation: drop the waitpid loop; the zombie stays, red.
        errno = 0
        #expect(kill(child, 0) == -1 && errno == ESRCH)
    }

    // Mutation: drop the 16 MiB bound; red.
    // Mutation: dup2 the stdout pipe onto stderr too; stdout starts with "err", red.
    @Test func stdoutIsBoundedAndStderrIsKeptApart() async {
        let script = "echo err >&2; /usr/bin/head -c 20000000 /dev/zero; exit 3"
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", script], environment: nil, timeout: .seconds(20))
        #expect(!r.timedOut)
        #expect(r.exitCode == 3)
        #expect(r.stdout.count == 16 << 20 && r.stdout.first == 0)
        #expect(r.stderr == Data("err\n".utf8))
    }

    // A child gone with 256 KiB, more than a pipe holds, still unread, and a descendant holding the
    // write end: every byte, at once. A socket stands in for the pipe so the bytes fit before the
    // read starts, which makes the drain's late wake-up certain rather than a race.
    // Mutation: stop at the exit without draining what is buffered (`if done { break }` before the
    // poll); nothing is read, red. Mutation: read to EOF after the exit (a 100 ms poll whatever
    // `done`); it waits for `giveUp`, red.
    @Test func afterTheExitWhatIsBufferedIsAllReadAndNoMore() throws {
        var fds: [Int32] = [-1, -1], size: Int32 = 1 << 20
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { close(fds[1]) }
        for (fd, opt) in [(fds[1], SO_SNDBUF), (fds[0], SO_RCVBUF)] { setsockopt(fd, SOL_SOCKET, opt, &size, socklen_t(MemoryLayout<Int32>.size)) }
        _ = fcntl(fds[1], F_SETFL, O_NONBLOCK) // a short write fails the test instead of hanging it
        let bulk = [UInt8](repeating: 7, count: 256 << 10)
        try #require(bulk.withUnsafeBytes { write(fds[1], $0.baseAddress, $0.count) } == bulk.count)
        let start = ContinuousClock.now
        let got = Runner.drain(fds[0], exited: { true }, giveUp: start + .seconds(3), limit: 1 << 20)
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(got.count == bulk.count)
    }

    // Mutation: ignore `environment` (pass the app's own alone); red.
    @Test func theEnvironmentIsLaidOverTheAppsOwn() async {
        let r = await Runner.process.run(
            URL(filePath: "/bin/sh"), ["-c", "printf '%s|%s' \"$CORESLOT_STATE_DIR\" \"${PATH:+set}\""],
            environment: ["CORESLOT_STATE_DIR": "/tmp/x"], timeout: .seconds(5))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "/tmp/x|set")
        #expect(r.exitCode == 0)
    }

    // Mutation: return `si_status` alone for a signal, not 128 + it; red.
    @Test func aSignalIs128PlusItsNumber() async {
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", "kill -TERM $$"], environment: nil, timeout: .seconds(5))
        #expect(r.exitCode == 128 + SIGTERM && !r.timedOut)
    }

    // Mutation: report a failed posix_spawn as exit 127; red.
    @Test func aMissingExecutableHasNoExitCode() async {
        let r = await Runner.process.run(URL(filePath: "/nonexistent/coreslot"), [], environment: nil, timeout: .seconds(5))
        #expect(r.exitCode == nil && !r.timedOut)
    }

    // Mutation: map every failure to start to nil; the argument list too long reads as not found, red.
    @Test func onlyANonExecutableIsNotFoundAndAnotherFailureFails() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let (plain, garbage) = (root.appending(path: "plain"), root.appending(path: "garbage"))
        try Data("#!/bin/sh\n".utf8).write(to: plain) // 0644: EACCES
        try Data("not a program".utf8).write(to: garbage)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: garbage.path) // ENOEXEC
        for url in [plain, garbage] {
            #expect(await Runner.process.run(url, [], environment: nil, timeout: .seconds(5)).exitCode == nil, "\(url.lastPathComponent)")
        }
        let long = await Runner.process.run(URL(filePath: "/bin/echo"), [String(repeating: "x", count: 2 << 20)], environment: nil, timeout: .seconds(5))
        #expect(long.exitCode == -E2BIG)
        #expect(interpret(long, binary: CoreslotBinary(url: plain, version: .minimum)) == .problem(.failed(exitCode: -E2BIG)))
    }
}
