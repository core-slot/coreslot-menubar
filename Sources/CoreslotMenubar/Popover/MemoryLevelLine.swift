import CoreslotKit
import SwiftUI

/// How much memory coreslot keeps free on a machine, under the watchdog's line: the level and the
/// extra, as `status` gives them, never as last asked for.
struct MemoryLevelLine: Equatable {
    let level: MemoryLevel
    let reserveExtraMiB: Int64
    /// "Light keeps 12 GiB free, plus 4 GiB and the 1 GiB margin".
    let keptText: String
    /// A level or an extra was asked for and no reading has followed yet.
    let switching: Bool
    /// The most the extra can be set to: the machine's memory in whole GiB.
    let maxGiB: Int64
    /// The machine it is of; nil for this Mac.
    var host: String?
    /// Another action runs on that machine, or its reading is old: the control waits.
    var blocked = false
}

/// A `coreslot memory` asked for, until the reading after it.
struct MemoryAsk: Equatable {
    var sent = false
}

extension MemoryLevel {
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

extension Store {
    /// Nil from a coreslot that gives no `settings`: it has no `coreslot memory` to run.
    func memoryLevelLine(_ doc: StatusDocument, _ remote: Remote? = nil) -> MemoryLevelLine? {
        guard let s = doc.settings else { return nil }
        let parts = [s.shareMiB, s.reserveExtraMiB].filter { $0 > 0 }.map(Formatting.size)
        let kept = parts.isEmpty ? "\(s.level.title) keeps only the 1 GiB margin free"
            : "\(s.level.title) keeps \(parts[0]) free, plus \(parts.dropFirst().map { "\($0) and " }.joined())the 1 GiB margin"
        let switching = remote.map { switch $0.machine.acting?.action { case .memory, .reserve: true; default: false } } ?? (memoryAsked != nil)
        return MemoryLevelLine(level: s.level, reserveExtraMiB: s.reserveExtraMiB, keptText: kept, switching: switching,
                               maxGiB: (doc.mem?.machineMiB ?? 0) / 1024, host: remote?.host, blocked: remote?.blocked != nil)
    }

    /// `coreslot memory <level>`, on `host` when given. Nothing is stopped by it, so nothing is
    /// asked; the control is disabled until the reading after the call; a failure is said under the lists.
    func setMemory(_ level: MemoryLevel, host: String? = nil) async { await setMemory(.memory(level), host: host) }

    /// `coreslot memory --reserve <mib>M`, as `setMemory`.
    func setReserve(mib: Int64, host: String? = nil) async { await setMemory(.reserve(mib: max(0, mib)), host: host) }

    private func setMemory(_ action: CoreslotAction, host: String?) async {
        guard document(on: host)?.settings != nil, host != nil || memoryAsked == nil else { return }
        if let host { return await hostReader.act(action, on: host) }
        memoryAsked = MemoryAsk()
        await act(action) { _ in memoryAsked?.sent = true }
    }
}

struct MemoryLevelLineView: View {
    let line: MemoryLevelLine
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Memory kept free", selection: Binding(get: { line.level }, set: { new in
                    Task { await store.setMemory(new, host: line.host) }
                })) {
                    ForEach(MemoryLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                Spacer(minLength: 6)
                if line.switching { ProgressView().controlSize(.mini) }
                Stepper("Keep free: \(line.reserveExtraMiB / 1024) GiB", value: Binding(get: { line.reserveExtraMiB / 1024 }, set: { gib in
                    Task { await store.setReserve(mib: gib * 1024, host: line.host) }
                }), in: 0...max(0, line.maxGiB))
                .font(.caption).controlSize(.mini).fixedSize()
            }
            .disabled(line.switching || line.blocked)
            Text(line.keptText).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.bottom, 8)
    }
}
