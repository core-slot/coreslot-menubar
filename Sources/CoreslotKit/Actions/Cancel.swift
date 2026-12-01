import Foundation

package enum CancelOutcome: Sendable, Equatable {
    /// coreslot published the request; the ticket's owner finds it on its next poll.
    case requested
    /// Exit 75, which has several causes: `status` read again, to say what it now sees.
    case refused(StatusReading)
    case failed(Problem)
}

/// `coreslot cancel <id>`, built by `CoreslotAction` here as on another machine: an id of the
/// grammar never reads as a flag.
package func cancel(_ id: CoreslotID, using binary: CoreslotBinary, runner: Runner) async -> CancelOutcome {
    let r = await runner.run(binary.url, CoreslotAction.cancel(id).argv, environment: nil, timeout: .seconds(5))
    if r.timedOut { return .failed(.timedOut) }
    switch r.exitCode {
    case 0: return .requested
    case 75:
        return .refused(await readStatus(binary, runner: runner))
    case nil: return .failed(.notFound)
    case let code?: return .failed(.failed(exitCode: code))
    }
}
