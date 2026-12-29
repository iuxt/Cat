import Kit
import SwiftUI

enum CPUBarMode: String, CaseIterable {
    case cores, clusters, total, split

    var title: String {
        switch self {
        case .cores: "Per core"
        case .clusters: "By core type"
        case .total: "Total usage"
        case .split: "System and user"
        }
    }
}

/// Match Mach's CPU indices to the hardware IDs, even if the device tree
/// enumerates them in another order. Unknown cores retain the widget color.
struct CPUBarDisplay {
    let types: [Int: coreType]
    typealias Group = (type: coreType, name: String, key: String, fallback: SColor)
    let availableGroups: [Group]
    private static let groups: [Group] = [
        (.efficiency, "Efficiency cores", "eCoresColor", .teal),
        (.performance, "Performance cores", "pCoresColor", .indigo),
        (.super, "Super cores", "sCoresColor", .orange)
    ]

    init(cores: [core_s]) {
        let byID = Dictionary(cores.map { (Int($0.id), $0.type) }, uniquingKeysWith: { first, _ in first })
        types = byID
        availableGroups = Self.groups.filter { byID.values.contains($0.type) }
    }

    func columns(for load: CPU_Load, mode: CPUBarMode, colors: [coreType: Color],
                 split: @autoclosure () -> [ColorValue]) -> [[ColorValue]] {
        switch mode {
        case .cores where !load.usagePerCore.isEmpty:
            return load.usagePerCore.enumerated().map { index, value in
                [ColorValue(value, color: types[index].flatMap { colors[$0] })]
            }
        case .clusters:
            let groups: [(coreType, Double?)] = [
                (.efficiency, load.usageECores), (.performance, load.usagePCores), (.super, load.usageSCores)
            ]
            let columns = groups.compactMap { type, usage in
                usage.map { [ColorValue($0, color: colors[type])] }
            }
            if !columns.isEmpty { return columns }
        case .split: return [split()]
        default: break
        }
        return [[ColorValue(load.totalUsage)]]
    }
}
