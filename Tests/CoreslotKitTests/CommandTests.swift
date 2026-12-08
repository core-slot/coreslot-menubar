import Foundation
import Synchronization
import Testing
@testable import CoreslotKit

private let idA = CoreslotID("01794600000000000000-0000041001-000004")!
private let idB = CoreslotID("01794600000000000000-0000041010-000001")!

/// Answers every run with `answer` and keeps what it was asked to run.
private final class Recorder: Sendable {
    let calls = Mutex<[(exe: URL, args: [String], timeout: Duration)]>([])
    let answer: RunResult

    init(_ answer: RunResult) { self.answer = answer }

    var runner: Runner {
        Runner { exe, args, _, timeout in
            self.calls.withLock { $0.append((exe, args, timeout)) }
            return self.answer
        }
    }
}

@Suite struct CommandTests {
    // Mutation: send `--off` to mark on (`on ? ["--off"] : []`); the two mark rows swap, red.
    // Mutation: format a size in GiB (`"\(mib / 1024)G"`); 6144M reads 6G, red.
    // Mutation: send a reserve of 0 as no size (`mib > 0 ? … : []`); the 0M row, red.
    @Test(arguments: [
        (CoreslotAction.cancel(idA), ["cancel", "\(idA)"]),
        (.move(idA, .first), ["move", "\(idA)", "--first"]), (.move(idA, .last), ["move", "\(idA)", "--last"]),
        (.move(idA, .before(idB)), ["move", "\(idA)", "--before", "\(idB)"]),
        (.move(idA, .after(idB)), ["move", "\(idA)", "--after", "\(idB)"]),
        (.start(idA), ["start", "\(idA)"]), (.watch(enforce: true), ["watch", "enforce"]), (.watch(enforce: false), ["watch", "observe"]),
        (.mark(quiet: true, idA, on: true), ["quiet", "\(idA)"]), (.mark(quiet: true, idA, on: false), ["quiet", "\(idA)", "--off"]),
        (.mark(quiet: false, idA, on: true), ["no-stop", "\(idA)"]), (.mark(quiet: false, idA, on: false), ["no-stop", "\(idA)", "--off"]),
        (.trim(idA), ["trim", "\(idA)"]), (.trimTo(idA, mib: 6144), ["trim", "\(idA)", "--to", "6144M"]), (.stop(idA), ["stop", "\(idA)"]),
        (.memory(.light), ["memory", "light"]), (.memory(.max), ["memory", "max"]),
        (.reserve(mib: 4096), ["memory", "--reserve", "4096M"]), (.reserve(mib: 0), ["memory", "--reserve", "0M"]),
    ] as [(CoreslotAction, [String])])
    func everyActionsArguments(_ a: CoreslotAction, _ want: [String]) {
        #expect(a.argv == want)
    }

    // Mutation: test the length alone (drop the per-byte check); `x; rm -rf ~` padded to 38 is an
    // id, red. Mutation: take any Unicode digit (`Character.isNumber`); the full-width id passes, red.
    // Mutation: accept a prefix (`b.count >= 38`, check the first 38); a ticket's name, which ends
    // in its label, is an id, red.
    @Test func onlyTheIDGrammarIsAnID() {
        #expect(CoreslotID("01794600000000000000-0000041001-000004")?.description == "01794600000000000000-0000041001-000004")
        for bad in ["", "x; rm -rf ~", "x; rm -rf ~" + String(repeating: "0", count: 27), "0179460000000000000-0000041001-000004",
                    "01794600000000000000-0000041001-000004-web_app", "01794600000000000000_0000041001_000004",
                    "0179460000000000000\u{FF10}-0000041001-000004", "-1794600000000000000-0000041001-000004"] {
            #expect(CoreslotID(bad) == nil, "\(bad)")
        }
    }

    // A label is any bytes a job chose; actions take ids alone, and an id is never a label or a name.
    // Mutation: as above, accept a prefix; a hold's or ticket's name, which ends in its label's
    // file form, becomes an id, red.
    @Test func aLabelNeverReachesAnArgument() throws {
        let label = "x; rm -rf ~ $(id) `id`"
        let doc = try StatusDocument.decode(Fixture.data("status-v2-busy.json") { raw in
            for key in ["holds", "tickets"] { raw[key] = (raw[key] as! [[String: Any]]).map { $0.merging(["label": label]) { $1 } } }
        })
        let ids = (doc.holds.map(\.id) + doc.tickets.map(\.id)).compactMap(CoreslotID.init)
        #expect(ids.count == 6)
        #expect((doc.holds.map(\.name) + doc.tickets.map(\.name!) + [label]).allSatisfy { CoreslotID($0) == nil })
        for id in ids {
            for a: CoreslotAction in [.cancel(id), .move(id, .before(ids[0])), .start(id), .mark(quiet: true, id, on: true), .trimTo(id, mib: 1), .stop(id)] {
                let remote = try #require(sshArguments(host: "build-host", argv: a.argv))
                #expect(!remote.contains { $0.contains(label) || $0.contains("rm -rf") || $0.contains("$(") })
            }
        }
    }
}

@Suite struct TransportTests {
    // The host is the person's setting and goes after `--`: `ssh` takes `-oProxyCommand=x` as a
    // host name and refuses it (255, "hostname contains invalid characters").
    // Mutation: drop the `--`; the host reads as an option, red. Mutation: quote the remote string
    // differently (`$PATH` unquoted); red. Mutation: a 10 s deadline over ssh; red.
    @Test func testRemoteArgvExact() async {
        let rec = Recorder(RunResult(exitCode: 0))
        #expect(await perform(.trimTo(idA, mib: 6144), via: .ssh(host: "-oProxyCommand=x"), runner: rec.runner) == .done)
        let call = rec.calls.withLock { $0 }
        #expect(call.count == 1)
        #expect(call.first?.exe == URL(filePath: "/usr/bin/ssh") && call.first?.timeout == .seconds(20))
        let want = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2",
                    "--", "-oProxyCommand=x", #"PATH="$PATH:/opt/homebrew/bin:$HOME/.local/bin"; coreslot trim \#(idA) --to 6144M"#]
        let got = call.first?.args ?? []
        #expect(got.count == want.count)
        for (i, (g, w)) in zip(got, want).enumerated() { #expect(g == w, "element \(i)") }
    }

    // Mutation: run locally through `ssh` too (drop the `.local` case's own run); red. Mutation:
    // a 20 s deadline here; red.
    @Test func aLocalActionRunsTheBinaryWithItsArgumentsFor10s() async {
        let rec = Recorder(RunResult(exitCode: 0))
        let binary = URL(filePath: "/opt/homebrew/bin/coreslot")
        #expect(await perform(.stop(idA), via: .local(binary), runner: rec.runner) == .done)
        #expect(rec.calls.withLock { $0.map { "\($0.exe.path) \($0.args) \($0.timeout)" } } == ["\(binary.path) \(["stop", "\(idA)"]) 10.0 seconds"])
    }

    // The last check before the remote string is joined. Mutation: drop it (`guard true`); every
    // bad element reaches `ssh`, red. Mutation: allow a space; `a b` passes, red.
    @Test func anArgumentOutsideTheGrammarIsRefusedBeforeSsh() async {
        for bad in ["x;y", "a b", "", "$(id)", "`id`", "é", "a\nb", "'", "\"", "a|b", "~"] {
            #expect(sshArguments(host: "build-host", argv: ["trim", bad]) == nil, "\(bad)")
        }
        #expect(sshArguments(host: "build-host", argv: ["move", "\(idA)", "--before", "\(idB)"]) != nil)
        #expect(sshArguments(host: "build-host", argv: ["trim", "\(idA)", "--to", "6144M"]) != nil)
    }

    // Each exit status and line, one row each. Mutation: 255 always unreachable; the row of a connection that
    // dropped after it was made reads unreachable, red. Mutation: classify 255 locally as over ssh;
    // the local 255 row reads unreachable, red. Mutation: read 70 as too old; red.
    @Test(arguments: [
        (0, "", false, true, ActionOutcome.done),
        (75, "coreslot: no live hold 01794600000000000000-0000041001-000004\nusage", false, true, .refused("coreslot: no live hold 01794600000000000000-0000041001-000004")),
        (64, "coreslot: flag provided but not defined: -to\n", false, true, .tooOld("coreslot: flag provided but not defined: -to")),
        (70, "coreslot: internal error: open state: permission denied\n", false, false,
         .refused("coreslot: internal error: open state: permission denied")),
        (127, "sh: coreslot: command not found\n", false, true, .notFound),
        (255, "ssh: Could not resolve hostname build-host: nodename nor servname provided, or not known\n", false, true,
         .unreachable("ssh: Could not resolve hostname build-host: nodename nor servname provided, or not known")),
        (255, "ssh: connect to host test-host port 22: Connection refused\n", false, true, .unreachable("ssh: connect to host test-host port 22: Connection refused")),
        (255, "ssh: connect to host test-host port 22: Operation timed out\n", false, true, .unreachable("ssh: connect to host test-host port 22: Operation timed out")),
        (255, "ssh: connect to host test-host port 22: No route to host\n", false, true, .unreachable("ssh: connect to host test-host port 22: No route to host")),
        (255, "hostname contains invalid characters\n", false, true, .unreachable("hostname contains invalid characters")),
        (255, "user@test-host: Permission denied (publickey,password).\n", false, true, .authNeeded),
        (255, "Host key verification failed.\n", false, true, .authNeeded),
        (255, "Connection to test-host closed by remote host.\n", false, true, .noAnswer),
        (255, "", false, true, .noAnswer),
        (143, "", true, true, .noAnswer), (143, "", true, false, .noAnswer),
        (255, "ssh: connect to host test-host port 22: Connection refused\n", false, false, .refused("ssh: connect to host test-host port 22: Connection refused")),
    ] as [(Int32, String, Bool, Bool, ActionOutcome)])
    func eachExitIsClassified(_ code: Int32, _ stderr: String, _ timedOut: Bool, _ overSSH: Bool, _ want: ActionOutcome) async {
        let rec = Recorder(RunResult(exitCode: code, stderr: Data(stderr.utf8), timedOut: timedOut))
        let t: Transport = overSSH ? .ssh(host: "test-host") : .local(URL(filePath: "/usr/local/bin/coreslot"))
        #expect(await perform(.cancel(idA), via: t, runner: rec.runner) == want)
    }

    // Mutation: report no executable as not found over ssh too; `/usr/bin/ssh` missing would say
    // coreslot is not on the host, red.
    @Test func noSshIsUnreachableAndNoBinaryIsNotFound() async {
        let rec = Recorder(RunResult(exitCode: nil))
        #expect(await perform(.start(idA), via: .ssh(host: "test-host"), runner: rec.runner) == .unreachable("ssh could not be started"))
        #expect(await perform(.start(idA), via: .local(URL(filePath: "/nowhere/coreslot")), runner: rec.runner) == .notFound)
    }

    // v1's rule holds over ssh: a document is one whatever the exit code. Mutation: classify every
    // non-zero exit as a failure; the document printed with exit 3 is lost, red. Mutation: read for
    // 5 s over ssh; red.
    @Test func aStatusReadOverSshKeepsADocumentWhateverTheExit() async throws {
        let data = try Fixture.data("status-v2-busy.json")
        let rec = Recorder(RunResult(exitCode: 3, stdout: data))
        guard case .reading(.document(let doc, _)) = await readStatus(via: .ssh(host: "test-host"), runner: rec.runner) else {
            Issue.record("no document"); return
        }
        #expect(doc.holds.count == 3)
        let call = try #require(rec.calls.withLock { $0.first })
        #expect(call.args.last == #"PATH="$PATH:/opt/homebrew/bin:$HOME/.local/bin"; coreslot status --json"# && call.timeout == .seconds(15))
        let down = Recorder(RunResult(exitCode: 255, stderr: Data("ssh: connect to host test-host port 22: Connection refused\n".utf8)))
        #expect(await readStatus(via: .ssh(host: "test-host"), runner: down.runner) == .failed(.unreachable("ssh: connect to host test-host port 22: Connection refused")))
        #expect(await readStatus(via: .ssh(host: "test-host"), runner: Recorder(RunResult(exitCode: 3)).runner) == .reading(.problem(.stateUnreadable)))
    }

    // Mutation: keep stderr to `outputLimit`; all 10 000 bytes stay, red. Mutation: dup2 stderr onto
    // stdout; stdout carries the e's, red.
    @Test func stderrKeepsItsFirst4KiB() async {
        let script = "/usr/bin/head -c 10000 /dev/zero | /usr/bin/tr '\\0' e >&2; echo out"
        let r = await Runner.process.run(URL(filePath: "/bin/sh"), ["-c", script], environment: nil, timeout: .seconds(10))
        #expect(r.exitCode == 0 && !r.timedOut)
        #expect(r.stderr.count == 4096 && r.stderr.allSatisfy { $0 == UInt8(ascii: "e") })
        #expect(r.stdout == Data("out\n".utf8))
    }
}
