/// How long you can go quiet, talking without the key, before Lair takes your answer as finished and sends it.
public enum SendingPause: String, Codable, CaseIterable, Sendable {
    case short, normal, long

    public var seconds: Double {
        switch self {
        case .short: 0.8
        case .normal: 1.5
        case .long: 2.5
        }
    }
}
