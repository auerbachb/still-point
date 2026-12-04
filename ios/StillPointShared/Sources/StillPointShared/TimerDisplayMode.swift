import Foundation

public enum TimerDisplayMode: String, CaseIterable, Sendable {
    case number, blocks
    case numberBlocks = "number-blocks"
    case carrier

    public var label: String {
        switch self {
        case .number: return "Number"
        case .blocks: return "Blocks"
        case .numberBlocks: return "Number + blocks"
        case .carrier: return "Carrier"
        }
    }
    public var detail: String {
        switch self {
        case .number: return "An exact countdown with less visual detail."
        case .blocks: return "Milestones without large changing digits."
        case .numberBlocks: return "Exact time and progress milestones."
        case .carrier: return "Sand or rocks move between piles as time passes."
        }
    }
    public func resolved(minimal: Bool, buddy: Bool = false) -> TimerDisplayMode {
        if minimal { return .number }
        return buddy && self == .carrier ? .numberBlocks : self
    }
}

public enum TimerDisplayModePrefs {
    public static let key = "sp_timerDisplayMode"
    public static func load(defaults: UserDefaults = .standard) -> TimerDisplayMode {
        if defaults.object(forKey: key) != nil {
            guard let data = defaults.data(forKey: key), let record = try? JSONDecoder().decode(Record.self, from: data),
                  record.version == 1, let mode = TimerDisplayMode(rawValue: record.mode) else { return .numberBlocks }
            return mode
        }
        // Preserve the old animation and component choices. iOS never hid its digits.
        if defaults.bool(forKey: TimerDisplayPrefs.sandAnimationKey) { return .carrier }
        return SessionScreenPrefsStore.load(defaults: defaults).showBlockGrid ? .numberBlocks : .number
    }
    public static func save(_ mode: TimerDisplayMode, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Record(version: 1, mode: mode.rawValue)) { defaults.set(data, forKey: key) }
        defaults.set(mode == .carrier, forKey: TimerDisplayPrefs.sandAnimationKey)
        if mode != .carrier { SessionScreenPrefsStore.write(mode != .number, for: .blockGrid, defaults: defaults) }
    }
    public static func reset(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
    private struct Record: Codable { let version: Int; let mode: String }
}
