import Dispatch
import Foundation
@preconcurrency import Network

public actor LunaControlSession {
    public static let authPayloads: [Data] = [
        Data([
            0x55, 0x43, 0x44, 0x32, 0x01, 0x0C, 0x05, 0x0F,
            0x00, 0x00, 0x00, 0x00, 0x37, 0x05, 0x47, 0x7C,
        ]),
        Data([
            0x55, 0x43, 0x44, 0x32, 0x01, 0x0C, 0x04, 0x10,
            0x0F, 0x00, 0x00, 0x00, 0x08, 0x00, 0x02, 0x01,
            0x00, 0x00, 0x80, 0x00, 0x00, 0x08, 0x30, 0x08,
            0x0F, 0x08, 0x0B, 0x7C, 0x00, 0x8E, 0x7C,
        ]),
    ]

    private final class ManagedConnection {
        let connection: NWConnection
        let queue: DispatchQueue

        init(connection: NWConnection, queue: DispatchQueue) {
            self.connection = connection
            self.queue = queue
        }

        func cancel() {
            connection.cancel()
        }
    }

    private let host: String
    private let port: UInt16
    private let keepAliveInterval: Duration
    private var managedConnection: ManagedConnection?
    private var keepAliveTask: Task<Void, Never>?

    public init(host: String = "192.168.42.1", port: UInt16 = 6666, keepAliveInterval: Duration = .seconds(20)) {
        self.host = host
        self.port = port
        self.keepAliveInterval = keepAliveInterval
    }

    public func connect() async throws {
        if managedConnection == nil {
            managedConnection = try await openConnection()
        }
        do {
            try await sendHandshake()
            startKeepAliveIfNeeded()
        } catch {
            managedConnection?.cancel()
            managedConnection = try await openConnection()
            try await sendHandshake()
            startKeepAliveIfNeeded()
        }
    }

    public func refresh() async throws {
        try await connect()
    }

    public func disconnect() {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        managedConnection?.cancel()
        managedConnection = nil
    }

    public func withAuthorizedHTTPAccess<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await connect()
        return try await operation()
    }

    private func openConnection() async throws -> ManagedConnection {
        let queue = DispatchQueue(label: "luna.control.\(UUID().uuidString)")
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)

        return try await withCheckedThrowingContinuation { continuation in
            final class StateBox: @unchecked Sendable {
                var resumed = false
            }

            let box = StateBox()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(returning: ManagedConnection(connection: connection, queue: queue))
                case let .failed(error):
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(throwing: error)
                case .cancelled:
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private func sendHandshake() async throws {
        guard let managedConnection else {
            throw CancellationError()
        }

        for payload in Self.authPayloads {
            try await send(payload, over: managedConnection)
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private func send(_ data: Data, over managedConnection: ManagedConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            managedConnection.connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    private func startKeepAliveIfNeeded() {
        guard keepAliveTask == nil else {
            return
        }

        keepAliveTask = Task { [keepAliveInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: keepAliveInterval)
                if Task.isCancelled {
                    break
                }
                try? await self.refresh()
            }
        }
    }
}
