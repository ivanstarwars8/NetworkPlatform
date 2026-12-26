/// Gate the explicit start of an existing configuration. A background refresh must
/// never run this path: enabling a configuration can change the user's active VPN.
public enum TunnelActivation {
    public enum State: Equatable, Sendable {
        case ready, disabled, needsUpdate, busy, unavailable
    }

    public enum Failure: Error, Equatable, Sendable {
        case stillDisabled, updateRejected, busy, unavailable
    }

    /// The caller performs one atomic preference save for the engine, traffic
    /// options and enabled flag. Read back before handing off any secrets.
    @MainActor
    public static func run(
        load: () async throws -> Void,
        inspect: () -> State,
        saveEnabled: () async throws -> Void,
        launch: () throws -> Void,
        retryable: (Error) -> Bool
    ) async throws {
        for attempt in 0...1 {
            do {
                try Task.checkCancellation()
                try await load()
                try Task.checkCancellation()
                switch inspect() {
                case .unavailable: throw Failure.unavailable
                case .busy: throw Failure.busy
                case .ready: break
                case .disabled, .needsUpdate:
                    try await saveEnabled()
                    try await load()
                    try Task.checkCancellation()
                    switch inspect() {
                    case .ready: break
                    case .disabled: throw Failure.stillDisabled
                    case .needsUpdate: throw Failure.updateRejected
                    case .busy: throw Failure.busy
                    case .unavailable: throw Failure.unavailable
                    }
                }
                try launch()
                return
            } catch {
                guard attempt == 0, retryable(error) else { throw error }
            }
        }
    }
}
