import Foundation

/// The document `coreslot status --json` prints, schema 1, as
/// https://github.com/core-slot/coreslot/blob/v0.14.0/docs/status-json.md lists it.
///
/// Only the keys the app reads are decoded; the others are ignored, as unknown keys are. A key the
/// reference allows to be null or absent is optional, and so is every key coreslot 0.8.0 added, so
/// a 0.7.0 document decodes too; a key added since 0.8.0 is optional or takes its documented
/// default, so an older coreslot's document decodes as it did. The integers of `mem`, the holds and the tickets that feed
/// arithmetic, and every number of seconds, are clamped by `Clamp`.
package struct StatusDocument: Decodable, Sendable, Equatable {
    package let stateDir: String
    package let formatUnderstood: Bool
    package let formatError: String
    package let configError: String
    package let degraded: Degraded?
    package let mem: Mem?
    package let watch: Watch
    package let holds: [Hold]
    package let tickets: [Ticket]
    /// The ids of the tickets with a cancel pending, by whoever asked; none when absent.
    package let cancelRequests: [String]
    /// The ticket a waiter's re-election would pick now; nil with none, or from an older coreslot.
    package let head: String?
    /// Pending `coreslot start` requests; none when absent.
    package let startRequests: [StartRequest]
    /// The memory level and the extra kept free; nil from a coreslot without `coreslot memory`,
    /// and when the object is null or not one this app can read.
    package let settings: Settings?

    enum CodingKeys: String, CodingKey {
        case schema
        case stateDir = "state_dir"
        case formatUnderstood = "format_understood"
        case formatError = "format_error"
        case configError = "config_error"
        case degraded, mem, watch, holds, tickets
        case cancelRequests = "cancel_requests"
        case head
        case startRequests = "start_requests"
        case settings
    }

    package struct Settings: Decodable, Sendable, Equatable {
        package let level: MemoryLevel
        /// The level's share of the machine, and the extra on top, in MiB.
        package let shareMiB: Int64
        package let reserveExtraMiB: Int64

        enum CodingKeys: String, CodingKey { case level, shareMiB = "share_mib", reserveExtraMiB = "reserve_extra_mib" }
    }

    package struct StartRequest: Decodable, Sendable, Equatable {
        package let ticket: String
        package let ageS: Double
        /// Older than 10 s while its ticket still waits: its run will not act on it.
        package let unanswered: Bool

        enum CodingKeys: String, CodingKey { case ticket, ageS = "age_s", unanswered }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (ticket, ageS) = (try c.decode(String.self, forKey: .ticket), try c.decodeSeconds(.ageS))
            unanswered = try c.decode(Bool.self, forKey: .unanswered)
        }
    }

    package struct Degraded: Decodable, Sendable, Equatable {
        package let reason: String
    }

    package struct Mem: Decodable, Sendable, Equatable {
        package let reservedMiB: Int64
        package let freeMiB: Int64
        package let machineMiB: Int64?
        package let reserveMiB: Int64?
        package let headroomMiB: Int64?
        package let roomMiB: Int64?

        enum CodingKeys: String, CodingKey {
            case reservedMiB = "reserved_mib"
            case freeMiB = "free_mib"
            case machineMiB = "machine_mib"
            case reserveMiB = "reserve_mib"
            case headroomMiB = "headroom_mib"
            case roomMiB = "room_mib"
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (reservedMiB, freeMiB) = (try c.decode(.reservedMiB, in: Clamp.amount), try c.decode(.freeMiB, in: Clamp.amount))
            machineMiB = try c.decodeIfPresent(.machineMiB, in: Clamp.amount)
            reserveMiB = try c.decodeIfPresent(.reserveMiB, in: Clamp.amount)
            headroomMiB = try c.decodeIfPresent(.headroomMiB, in: Clamp.signed)
            roomMiB = try c.decodeIfPresent(.roomMiB, in: Clamp.signed)
        }
    }

    package struct Watch: Decodable, Sendable, Equatable {
        package let level: String
        package let protecting: Bool
        package let reason: String
        package let learning: Int64
        /// The hold the next stop round lists first, by name; empty when none or absent.
        package let nextVictim: String
        /// `enforce` or `observe`; nil from a coreslot older than `coreslot watch`.
        package let mode: String?
        /// `config` or `override`; nil when absent.
        package let modeSource: String?
        /// When an override ends; 0 for none, or until switched back.
        package let modeUntilNS: Int64

        enum CodingKeys: String, CodingKey {
            case level, protecting, reason, learning
            case nextVictim = "next_victim", mode, modeSource = "mode_source", modeUntilNS = "mode_until_ns"
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (level, protecting) = (try c.decode(String.self, forKey: .level), try c.decode(Bool.self, forKey: .protecting))
            (reason, learning) = (try c.decode(String.self, forKey: .reason), try c.decode(Int64.self, forKey: .learning))
            nextVictim = try c.decodeIfPresent(String.self, forKey: .nextVictim) ?? ""
            (mode, modeSource) = (try c.decodeIfPresent(String.self, forKey: .mode), try c.decodeIfPresent(String.self, forKey: .modeSource))
            modeUntilNS = try c.decodeIfPresent(.modeUntilNS, in: Clamp.time) ?? 0
        }
    }

    package struct Hold: Decodable, Sendable, Equatable {
        package let name: String
        package let label: String
        package let pid: Int64
        package let startNS: Int64
        package let heldForS: Double
        package let arrivalNS: Int64
        package let needMiB: Int64
        package let footprintMiB: Int64
        package let stops: Int64
        /// Present and true for container work only.
        package let container: Bool?
        package let typicalS: Int64?
        package let leftS: Int64?
        package let stoppable: Bool?
        /// The name's first three fields, what `trim`, `stop` and the marks take; read from the name
        /// when absent, as the reference defines it.
        package let id: String
        /// The need it was admitted with; `need_mib` when absent, which the reference says it equals then.
        package let askedMiB: Int64
        package let trimmed: Bool
        /// Present while its run applies a target set with `coreslot trim --to`.
        package let targetMiB: Int64?
        /// Started on a `coreslot start` request, whatever the room.
        package let forced: Bool
        package let quiet: Bool
        package let noStop: Bool
        /// For how long its tree has used next to no CPU, once that passes 30 minutes.
        package let noCPUS: Int64?
        package let ownerExited: Bool

        enum CodingKeys: String, CodingKey {
            case id, askedMiB = "asked_mib", trimmed, targetMiB = "target_mib", forced, quiet, noStop = "no_stop"
            case noCPUS = "no_cpu_s", ownerExited = "owner_exited"
            case name, label, pid
            case startNS = "start_ns"
            case heldForS = "held_for_s"
            case arrivalNS = "arrival_ns"
            case needMiB = "need_mib"
            case footprintMiB = "footprint_mib"
            case stops, container
            case typicalS = "typical_s"
            case leftS = "left_s"
            case stoppable
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (name, label, pid) = (try c.decode(String.self, forKey: .name), try c.decode(String.self, forKey: .label), try c.decode(Int64.self, forKey: .pid))
            (startNS, arrivalNS) = (try c.decode(.startNS, in: Clamp.time), try c.decode(.arrivalNS, in: Clamp.time))
            (heldForS, needMiB, footprintMiB) = (try c.decodeSeconds(.heldForS), try c.decode(.needMiB, in: Clamp.amount), try c.decode(.footprintMiB, in: Clamp.amount))
            (stops, container) = (try c.decode(Int64.self, forKey: .stops), try c.decodeIfPresent(Bool.self, forKey: .container))
            (typicalS, leftS) = (try c.decodeIfPresent(.typicalS, in: Clamp.amount), try c.decodeIfPresent(.leftS, in: Clamp.amount))
            stoppable = try c.decodeIfPresent(Bool.self, forKey: .stoppable)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? name.split(separator: "-", maxSplits: 3).prefix(3).joined(separator: "-")
            (askedMiB, targetMiB) = (try c.decodeIfPresent(.askedMiB, in: Clamp.amount) ?? needMiB, try c.decodeIfPresent(.targetMiB, in: Clamp.amount))
            (trimmed, forced) = (try c.flag(.trimmed), try c.flag(.forced))
            (quiet, noStop, ownerExited) = (try c.flag(.quiet), try c.flag(.noStop), try c.flag(.ownerExited))
            noCPUS = try c.decodeIfPresent(.noCPUS, in: Clamp.amount)
        }
    }

    package struct Ticket: Decodable, Sendable, Equatable {
        package let name: String?
        package let id: String
        package let label: String
        /// The requester's pid, its `coreslot run`; nil from a coreslot that does not give it.
        package let pid: Int64?
        package let needMiB: Int64
        package let createdNS: Int64
        package let waitedS: Double
        package let position: Int64
        package let state: String
        package let expectedWaitS: Int64?
        package let quiet: Bool
        package let noStop: Bool

        enum CodingKeys: String, CodingKey {
            case quiet, noStop = "no_stop"
            case name, id, label, pid
            case needMiB = "need_mib"
            case createdNS = "created_ns"
            case waitedS = "waited_s"
            case position, state
            case expectedWaitS = "expected_wait_s"
        }

        package init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            (name, id, label) = (try c.decodeIfPresent(String.self, forKey: .name), try c.decode(String.self, forKey: .id), try c.decode(String.self, forKey: .label))
            pid = try c.decodeIfPresent(Int64.self, forKey: .pid)
            (needMiB, createdNS) = (try c.decode(.needMiB, in: Clamp.amount), try c.decode(.createdNS, in: Clamp.time))
            (waitedS, position) = (try c.decodeSeconds(.waitedS), try c.decode(Int64.self, forKey: .position))
            (state, expectedWaitS) = (try c.decode(String.self, forKey: .state), try c.decodeIfPresent(.expectedWaitS, in: Clamp.amount))
            (quiet, noStop) = (try c.flag(.quiet), try c.flag(.noStop))
        }

        /// Waiting or stalled: in the queue, where a dead ticket only awaits reconciliation.
        package var live: Bool { state != "dead" }
    }

    /// Throws `OtherSchema` for a schema other than 1, whatever its other keys.
    package init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.checkSchema(.schema)
        (stateDir, formatUnderstood) = (try c.decode(String.self, forKey: .stateDir), try c.decode(Bool.self, forKey: .formatUnderstood))
        formatError = try c.decode(String.self, forKey: .formatError)
        (configError, degraded) = (try c.decode(String.self, forKey: .configError), try c.decodeIfPresent(Degraded.self, forKey: .degraded))
        (mem, watch) = (try c.decodeIfPresent(Mem.self, forKey: .mem), try c.decode(Watch.self, forKey: .watch))
        (holds, tickets) = (try c.decode([Hold].self, forKey: .holds), try c.decode([Ticket].self, forKey: .tickets))
        cancelRequests = try c.decodeIfPresent([String].self, forKey: .cancelRequests) ?? []
        head = try c.decodeIfPresent(String.self, forKey: .head)
        startRequests = try c.decodeIfPresent([StartRequest].self, forKey: .startRequests) ?? []
        // A level this app does not know is no setting, never a document it cannot read.
        settings = (try? c.decodeIfPresent(Settings.self, forKey: .settings)) ?? nil
    }

    package static func decode(_ data: Data) throws -> StatusDocument { try JSONDecoder().decode(StatusDocument.self, from: data) }
}

extension KeyedDecodingContainer {
    /// A boolean that is false when absent, as every mark and flag added since 0.8.0 is.
    func flag(_ key: Key) throws -> Bool { try decodeIfPresent(Bool.self, forKey: key) ?? false }
}

extension StatusDocument.Settings {
    package init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        level = try c.decode(MemoryLevel.self, forKey: .level)
        (shareMiB, reserveExtraMiB) = (try c.decode(.shareMiB, in: Clamp.amount), try c.decode(.reserveExtraMiB, in: Clamp.amount))
    }
}
