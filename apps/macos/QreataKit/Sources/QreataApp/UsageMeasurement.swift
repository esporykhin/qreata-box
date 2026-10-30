import Foundation

/// Optional, first-party milestones. No SDK, media, file path, account or hardware ID.
/// A random installation UUID is deliberately unrelated to the licensing device ID.
@MainActor
final class UsageMeasurement: ObservableObject {
    enum Milestone: String, Codable, CaseIterable {
        case firstOpen = "app_first_open"
        case firstRecording = "first_recording_completed"
        case firstExport = "first_export_completed"
    }
    struct Payload: Codable, Equatable {
        let schema: Int
        let installation_id: UUID
        let event: String
        let installation_kind: String
        let app_version: String
        let os_major: Int
        let is_test: Bool
    }
    private struct State: Codable {
        var consent: Bool?
        var installationID: UUID?
        var kind: String
        var seen: Set<Milestone> = []
        var pending: [Payload] = []
    }
    static let shared = UsageMeasurement()
    static let storageKey = "measurement.milestones.v1"
    @Published private(set) var consent: Bool?
    private var state: State
    private let defaults: UserDefaults
    private let version: String
    private let osMajor: Int
    private let isTest: Bool
    private let send: (Payload) async -> Bool
    private var flushTask: Task<Void, Never>?
    private var generation = UUID()

    init(defaults: UserDefaults = .standard, existingInstallation: Bool? = nil,
         version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
         osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
         isTest: Bool = UsageMeasurement.testBuild,
         send: @escaping (Payload) async -> Bool = UsageMeasurement.sendPayload) {
        self.defaults = defaults
        self.version = version
        self.osMajor = osMajor
        self.isTest = isTest
        self.send = send
        let existing = existingInstallation ?? Self.hasPreviousTrial()
        state = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) }
            ?? State(kind: existing ? "existing" : "new")
        consent = state.consent
        persist()
    }

    func begin() {
        guard consent == true else { return }
        record(.firstOpen)
        scheduleFlush()
    }

    func setConsent(_ allowed: Bool) {
        generation = UUID()
        flushTask?.cancel()
        flushTask = nil
        consent = allowed
        state.consent = allowed
        if !allowed {
            for payload in state.pending {
                if let event = Milestone(rawValue: payload.event) { state.seen.remove(event) }
            }
            state.pending.removeAll()
        }
        persist()
        if allowed { begin() }
    }

    func record(_ event: Milestone) {
        guard consent == true, !state.seen.contains(event) else { return }
        if state.installationID == nil { state.installationID = UUID() }
        guard let id = state.installationID else { return }
        state.seen.insert(event)
        state.pending.append(Payload(schema: 1, installation_id: id, event: event.rawValue,
                                     installation_kind: state.kind, app_version: version,
                                     os_major: osMajor, is_test: isTest))
        persist()
        scheduleFlush()
    }

    /// Kept sequential: an older request can never acknowledge a later milestone.
    /// UUID + milestone is also unique on the server, covering lost acknowledgements.
    func flushPending() async -> Bool {
        let run = generation
        while consent == true, run == generation, let payload = state.pending.first {
            guard !Task.isCancelled else { return false }
            let accepted = await send(payload)
            guard run == generation, consent == true, !Task.isCancelled else { return false }
            guard accepted else { return false }
            state.pending.removeFirst()
            persist()
        }
        return true
    }

    private func scheduleFlush() {
        guard flushTask == nil, !state.pending.isEmpty else { return }
        let run = generation
        flushTask = Task { [weak self] in
            var delay: UInt64 = 60
            while let self, self.generation == run, !Task.isCancelled {
                if await self.flushPending() { break }
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
                catch { break }
                delay = min(delay * 2, 900)
            }
            if self?.generation == run { self?.flushTask = nil }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.storageKey) }
    }

    private static func hasPreviousTrial() -> Bool {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return true }
        return FileManager.default.fileExists(atPath: support.appendingPathComponent("Qreata/trial.json").path)
    }

    nonisolated static var testBuild: Bool {
        #if DEBUG
        return true
        #else
        return ProcessInfo.processInfo.environment["QREATA_MEASUREMENT_TEST"] == "1"
        #endif
    }

    nonisolated static func sendPayload(_ payload: Payload) async -> Bool {
        var request = URLRequest(url: URL(string: "https://qreata.cc/api/app/events")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        request.httpBody = try? JSONEncoder().encode(payload)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 204
        } catch { return false }
    }
}
