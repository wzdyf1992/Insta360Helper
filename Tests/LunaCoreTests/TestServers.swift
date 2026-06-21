import Dispatch
import Foundation
@preconcurrency import Network

struct TestHTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
}

struct TestHTTPResponse {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
}

final class TestHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.http.server")
    private let handler: @Sendable (TestHTTPRequest) -> TestHTTPResponse

    init(handler: @escaping @Sendable (TestHTTPRequest) -> TestHTTPResponse) throws {
        self.listener = try NWListener(using: .tcp, on: .any)
        self.handler = handler
    }

    func start() async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            final class StateBox: @unchecked Sendable {
                var resumed = false
            }

            let box = StateBox()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(returning: Int(self.listener.port!.rawValue))
                case let .failed(error):
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection: connection, buffer: Data())
    }

    private func receive(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data {
                var nextBuffer = buffer
                nextBuffer.append(data)
                if let request = self.parseRequest(from: nextBuffer) {
                    let response = self.handler(request)
                    self.send(response: response, over: connection)
                    return
                }
                if !isComplete, error == nil {
                    self.receive(connection: connection, buffer: nextBuffer)
                    return
                }
            }
            connection.cancel()
        }
    }

    private func send(response: TestHTTPResponse, over connection: NWConnection) {
        let reasonPhrase = switch response.statusCode {
        case 200: "OK"
        case 206: "Partial Content"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 416: "Range Not Satisfiable"
        default: "Test"
        }

        var headerLines = [
            "HTTP/1.1 \(response.statusCode) \(reasonPhrase)",
            "Content-Length: \(response.body.count)",
            "Connection: close",
        ]
        headerLines.append(contentsOf: response.headers.map { "\($0): \($1)" })
        headerLines.append("")
        headerLines.append("")

        let headerData = headerLines.joined(separator: "\r\n").data(using: .utf8) ?? Data()
        connection.send(content: headerData + response.body, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func parseRequest(from data: Data) -> TestHTTPRequest? {
        guard let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") else {
            return nil
        }

        let headerText = text.components(separatedBy: "\r\n\r\n")[0]
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return nil
        }

        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            return nil
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let components = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard components.count == 2 else { continue }
            headers[components[0].trimmingCharacters(in: .whitespaces)] = components[1].trimmingCharacters(in: .whitespaces)
        }

        return TestHTTPRequest(method: parts[0], path: parts[1], headers: headers)
    }
}

final class TestAuthServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.auth.server")
    private let closeAfterFirstReceive: Bool
    private let storageQueue = DispatchQueue(label: "test.auth.storage")
    private var receivedConnections: [Data] = []

    init(closeAfterFirstReceive: Bool = false) throws {
        self.listener = try NWListener(using: .tcp, on: .any)
        self.closeAfterFirstReceive = closeAfterFirstReceive
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            final class StateBox: @unchecked Sendable {
                var resumed = false
            }

            let box = StateBox()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(returning: self.listener.port!.rawValue)
                case let .failed(error):
                    guard !box.resumed else { return }
                    box.resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    func joinedData() -> Data {
        storageQueue.sync {
            receivedConnections.reduce(into: Data()) { partial, next in
                partial.append(next)
            }
        }
    }

    func connectionCount() -> Int {
        storageQueue.sync {
            receivedConnections.count
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        storageQueue.sync {
            receivedConnections.append(Data())
        }
        receive(connection: connection)
    }

    private func receive(connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.storageQueue.sync {
                    let index = max(self.receivedConnections.count - 1, 0)
                    self.receivedConnections[index].append(data)
                }
                if self.closeAfterFirstReceive {
                    connection.cancel()
                    return
                }
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }

            self.receive(connection: connection)
        }
    }
}
