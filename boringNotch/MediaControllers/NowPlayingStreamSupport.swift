import Foundation

enum TimedProcessRunner {
    static func exitsSuccessfully(
        _ process: Process,
        timeout: Duration
    ) async throws -> Bool {
        try Task.checkCancellation()

        let terminations = AsyncStream<Bool> { continuation in
            process.terminationHandler = { process in
                continuation.yield(
                    process.terminationReason == .exit && process.terminationStatus == 0
                )
                continuation.finish()
            }
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            throw error
        }

        defer { process.terminationHandler = nil }

        return try await withTaskCancellationHandler {
            let succeeded = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await succeeded in terminations {
                        return succeeded
                    }
                    return false
                }
                group.addTask {
                    try? await Task.sleep(for: timeout)
                    return false
                }

                let result = await group.next() ?? false
                group.cancelAll()
                return result
            }

            try Task.checkCancellation()
            stop(process)
            return succeeded
        } onCancel: {
            stop(process)
        }
    }

    static func stop(_ process: Process) {
        guard process.isRunning else { return }
        _ = kill(process.processIdentifier, SIGKILL)
    }
}

enum NowPlayingError: Error, Sendable { case unavailable }

struct NowPlayingResources: Sendable {
    let adapterScriptURL: URL
    let adapterFrameworkPath: String
    let testClientURL: URL

    static func load(from bundle: Bundle = .main) throws -> Self {
        let fileManager = FileManager.default

        guard let scriptURL = bundle.url(
            forResource: "mediaremote-adapter",
            withExtension: "pl"
        ), fileManager.isReadableFile(atPath: scriptURL.path) else {
            throw NowPlayingError.unavailable
        }

        guard let privateFrameworksPath = bundle.privateFrameworksPath else {
            throw NowPlayingError.unavailable
        }
        let frameworkPath = privateFrameworksPath.appending("/MediaRemoteAdapter.framework")
        let frameworkExecutable = frameworkPath.appending("/MediaRemoteAdapter")
        guard fileManager.isExecutableFile(atPath: frameworkExecutable) else {
            throw NowPlayingError.unavailable
        }

        guard let testClientURL = bundle.url(
            forResource: "MediaRemoteAdapterTestClient",
            withExtension: nil
        ), fileManager.isExecutableFile(atPath: testClientURL.path) else {
            throw NowPlayingError.unavailable
        }

        return Self(
            adapterScriptURL: scriptURL,
            adapterFrameworkPath: frameworkPath,
            testClientURL: testClientURL
        )
    }

    /// A process that runs the adapter with `arguments` (after the framework
    /// path), wrapped in `adapterWatcher` so it cannot outlive the app.
    func adapterProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", Self.adapterWatcher, adapterScriptURL.path, adapterFrameworkPath] + arguments
        // Held open by the app: the watcher stops the adapter when it closes.
        process.standardInput = Pipe()
        return process
    }

    /// Runs the adapter (the script and arguments that follow it) in this very
    /// process, next to a watcher that stops it once the app is gone. Without
    /// it, the adapter outlived an app that was killed (Xcode's Stop button,
    /// Force Quit, a crash) and kept running with launchd as its parent.
    ///
    /// The watcher waits for end-of-file on stdin: the app holds the only write
    /// end of that pipe, and the system closes it however the app ends. Killing
    /// this process still stops the adapter at once, and the adapter's exit
    /// status is this process's own. Without a pipe on stdin, nothing is watched.
    private static let adapterWatcher = """
        my $adapter = $$;
        my $watcher = fork() // die "fork: $!";
        if ($watcher == 0) {
            exit 0 unless -p STDIN;
            open(STDOUT, ">", "/dev/null");
            my $rin = "";
            vec($rin, fileno(STDIN), 1) = 1;
            while (getppid() == $adapter) {
                next unless select(my $rout = $rin, undef, undef, 1) > 0;
                my $read = sysread(STDIN, my $buffer, 64);
                next unless defined $read && $read == 0;
                kill "TERM", $adapter;
                sleep 1;
                kill "KILL", $adapter;
                last;
            }
            exit 0;
        }
        exec($^X, @ARGV) or die "exec: $!";
        """
}

enum NowPlayingFailure: Equatable, Sendable {
    case setup
    case probe
    case runtime
}

enum NowPlayingAvailability: Equatable, Sendable {
    case unchecked
    case checking
    case available
    case unavailable(NowPlayingFailure)

    var isSelectable: Bool { self == .available }

    var failure: NowPlayingFailure? {
        guard case let .unavailable(failure) = self else { return nil }
        return failure
    }

    var offersManualRetry: Bool { failure == .probe }

    /// Whether a check that ended this way has to be made again. A lost stream is recovered with
    /// checks, and one that fails while the system is busy (a display or dock change) must not be
    /// the last, or Now Playing stays gone until the app is relaunched.
    func needsAnotherRecovery(afterAttempts attempts: Int) -> Bool {
        attempts > 0 && failure == .probe
    }

    var usesTemporaryFallback: Bool {
        guard let failure else { return false }
        return failure != .setup
    }

    var settingsMessage: LocalizedStringResource? {
        switch self {
        case .unchecked, .checking, .available:
            nil
        case .unavailable(.setup):
            LocalizedStringResource(
                "Notchyard's Now Playing components are unavailable. Reopen or reinstall the app.",
                comment: "Now Playing setup failure message shown when required bundled components cannot be used."
            )
        case .unavailable(.probe):
            LocalizedStringResource(
                "Notchyard could not verify Now Playing. Try again, or reopen the app if it keeps happening.",
                comment: "Recoverable Now Playing probe failure message."
            )
        case .unavailable(.runtime):
            LocalizedStringResource(
                "Notchyard lost its Now Playing connection. Reconnecting automatically...",
                comment: "Now Playing runtime failure message shown before an automatic recovery attempt."
            )
        }
    }
}

@MainActor
final class NowPlayingStreamSession {
    private let process: Process
    private let reader: JSONLinesPipeHandler
    private let onUpdate: @MainActor (NowPlayingUpdate) async -> Void
    private let onFailure: @MainActor () -> Void

    private var readTask: Task<Void, Never>?
    private var isStopped = false

    init(
        process: Process,
        reader: JSONLinesPipeHandler = JSONLinesPipeHandler(),
        onUpdate: @escaping @MainActor (NowPlayingUpdate) async -> Void,
        onFailure: @escaping @MainActor () -> Void
    ) {
        self.process = process
        self.reader = reader
        self.onUpdate = onUpdate
        self.onFailure = onFailure
    }

    func start() {
        guard readTask == nil, !isStopped else { return }

        process.standardOutput = reader.outputPipe
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finish()
            }
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            finish()
            return
        }

        let session = self
        readTask = Task { @MainActor [reader, session] in
            await reader.readJSONLines(as: NowPlayingUpdate.self) { update in
                await session.receive(update)
            }
            session.finish()
        }
    }

    func stop() {
        guard !isStopped else { return }
        cleanup()
    }

    private func receive(_ update: NowPlayingUpdate) async {
        guard !isStopped else { return }
        await onUpdate(update)
    }

    private func finish() {
        guard !isStopped else { return }
        cleanup()
        onFailure()
    }

    private func cleanup() {
        isStopped = true
        process.terminationHandler = nil
        readTask?.cancel()
        readTask = nil
        reader.close()
        TimedProcessRunner.stop(process)
    }

    deinit {
        process.terminationHandler = nil
        reader.close()
        TimedProcessRunner.stop(process)
    }
}

struct NowPlayingUpdate: Decodable, Sendable {
    let payload: NowPlayingPayload
    let diff: Bool?
}

struct NowPlayingPayload: Decodable, Sendable {
    let title: String?
    let artist: String?
    let album: String?
    let duration: Double?
    let elapsedTime: Double?
    let shuffleMode: Int?
    let repeatMode: Int?
    let artworkData: String?
    let timestamp: String?
    let playbackRate: Double?
    let playing: Bool?
    let parentApplicationBundleIdentifier: String?
    let bundleIdentifier: String?
    let volume: Double?
    @SupportedCommands private var supportedCommands: [NowPlayingCommand]?

    private var likeCommand: NowPlayingCommand? {
        supportedCommands?.first { $0.id == 21 }
    }

    /// Whether the player accepts a repeat change (ChangeRepeatMode 25 or ToggleRepeat 7).
    /// Browsers never register either, so their sessions cannot repeat. Nil when the list is absent.
    var repeatCommandSupported: Bool? {
        supportedCommands.map { commands in
            commands.contains { ($0.id == 25 || $0.id == 7) && $0.enabled != false }
        }
    }

    var likeCommandEnabled: Bool? {
        supportedCommands.map { _ in likeCommand?.enabled == true && likeCommand?.active != nil }
    }

    var likeCommandActive: Bool? {
        supportedCommands.map { _ in likeCommand?.active ?? false }
    }
}

private struct NowPlayingCommand: Decodable, Sendable {
    let id: Int
    let enabled: Bool?
    let active: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, enabled, options
        case active = "kMRMediaRemoteCommandInfoIsActiveKey"
    }

    init(from decoder: Decoder) throws {
        let command = try decoder.container(keyedBy: CodingKeys.self)
        id = try command.decode(Int.self, forKey: .id)
        enabled = try command.decodeIfPresent(Bool.self, forKey: .enabled)
        let options = try? command.nestedContainer(keyedBy: CodingKeys.self, forKey: .options)
        active = try? options?.decodeIfPresent(Bool.self, forKey: .active)
    }
}

// Stream diffs omit an unchanged list and use null to remove it.
@propertyWrapper
private struct SupportedCommands: Decodable, Sendable {
    let wrappedValue: [NowPlayingCommand]?

    init(wrappedValue: [NowPlayingCommand]?) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        wrappedValue = value.decodeNil() ? [] : try value.decode([NowPlayingCommand].self)
    }
}

private extension KeyedDecodingContainer {
    func decode(_ type: SupportedCommands.Type, forKey key: Key) throws -> SupportedCommands {
        guard contains(key) else { return SupportedCommands(wrappedValue: nil) }
        return try SupportedCommands(from: superDecoder(forKey: key))
    }
}
