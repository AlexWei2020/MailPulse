import Foundation
import Network

enum MailNetworkError: LocalizedError, Sendable {
    case invalidEndpoint(String, Int)
    case connectionFailed(String)
    case timeout
    case disconnected
    case protocolError(String)
    case authenticationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let host, let port):
            return "无效的服务器地址：\(host):\(port)"
        case .connectionFailed(let reason):
            return "网络连接失败：\(reason)"
        case .timeout:
            return "连接或响应超时"
        case .disconnected:
            return "服务器已断开连接"
        case .protocolError(let detail):
            return "协议错误：\(detail)"
        case .authenticationFailed(let detail):
            return "认证失败：\(detail)"
        }
    }
}

final class NetworkSession: @unchecked Sendable {
    private var connection: NWConnection?
    private var streamTask: URLSessionStreamTask?
    private var urlSession: URLSession?
    private let queue = DispatchQueue(label: "com.alexwei.mailpulse.network", qos: .userInitiated)
    private var buffer = Data()
    private var isClosed = false

    init() {}

    deinit {
        close()
    }

    func connect(host: String, port: Int, useTLS: Bool, timeout: TimeInterval = 15) async throws {
        guard !host.isEmpty, port > 0, port <= 65535, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw MailNetworkError.invalidEndpoint(host, port)
        }

        let parameters: NWParameters = useTLS ? .tls : .tcp
        let nwHost = NWEndpoint.Host(host)
        let conn = NWConnection(host: nwHost, port: nwPort, using: parameters)
        self.connection = conn

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let lock = NSLock()
            var resumed = false

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                lock.lock()
                let shouldResume = !resumed
                resumed = true
                lock.unlock()
                if shouldResume {
                    conn.cancel()
                    continuation.resume(throwing: MailNetworkError.timeout)
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    timer.cancel()
                    lock.lock()
                    let shouldResume = !resumed
                    resumed = true
                    lock.unlock()
                    if shouldResume {
                        continuation.resume()
                    }
                case .failed(let error):
                    timer.cancel()
                    lock.lock()
                    let shouldResume = !resumed
                    resumed = true
                    lock.unlock()
                    if shouldResume {
                        continuation.resume(throwing: MailNetworkError.connectionFailed(error.localizedDescription))
                    }
                case .waiting(let error):
                    // If network waits with an explicit DNS/refused error, let timeout catch transient waits
                    // unless it's a clear failure; we keep waiting until timeout or ready.
                    _ = error
                case .cancelled:
                    timer.cancel()
                    lock.lock()
                    let shouldResume = !resumed
                    resumed = true
                    lock.unlock()
                    if shouldResume {
                        continuation.resume(throwing: MailNetworkError.disconnected)
                    }
                default:
                    break
                }
            }

            timer.resume()
            conn.start(queue: queue)
        }
    }

    func connectStreamForSTARTTLS(host: String, port: Int) {
        let session = URLSession(configuration: .ephemeral)
        let task = session.streamTask(withHostName: host, port: port)
        self.urlSession = session
        self.streamTask = task
        task.resume()
    }

    func upgradeToTLS() {
        streamTask?.startSecureConnection()
    }

    func send(_ data: Data) async throws {
        if let streamTask {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                streamTask.write(data, timeout: 20) { error in
                    if let error {
                        continuation.resume(throwing: MailNetworkError.connectionFailed(error.localizedDescription))
                    } else {
                        continuation.resume()
                    }
                }
            }
            return
        }

        guard let connection, !isClosed else {
            throw MailNetworkError.disconnected
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: MailNetworkError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func sendLine(_ line: String) async throws {
        let payload = line.hasSuffix("\r\n") ? line : "\(line)\r\n"
        try await send(Data(payload.utf8))
    }

    func readLine(timeout: TimeInterval = 20) async throws -> String {
        let lineData = try await readLineData(timeout: timeout)
        return String(data: lineData, encoding: .utf8)
            ?? String(data: lineData, encoding: .isoLatin1)
            ?? ""
    }

    func readLineData(timeout: TimeInterval = 20) async throws -> Data {
        let lf = Data([0x0A])
        while true {
            if let range = buffer.range(of: lf) {
                let lineEnd = range.lowerBound
                let slice = buffer.subdata(in: 0..<lineEnd)
                buffer.removeSubrange(0..<range.upperBound)
                // Strip trailing \r if present
                if slice.last == 0x0D {
                    return slice.dropLast()
                }
                return slice
            }
            let chunk = try await receiveChunk(timeout: timeout)
            if chunk.isEmpty {
                throw MailNetworkError.disconnected
            }
            buffer.append(chunk)
        }
    }

    func readExactBytes(_ count: Int, timeout: TimeInterval = 30) async throws -> Data {
        guard count > 0 else { return Data() }
        while buffer.count < count {
            let chunk = try await receiveChunk(timeout: timeout)
            if chunk.isEmpty {
                throw MailNetworkError.disconnected
            }
            buffer.append(chunk)
        }
        let result = buffer.subdata(in: 0..<count)
        buffer.removeSubrange(0..<count)
        return result
    }

    private func receiveChunk(timeout: TimeInterval) async throws -> Data {
        if let streamTask {
            return try await withCheckedThrowingContinuation { continuation in
                streamTask.readData(ofMinLength: 1, maxLength: 65536, timeout: timeout) { data, atEOF, error in
                    if let error {
                        continuation.resume(throwing: MailNetworkError.connectionFailed(error.localizedDescription))
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if atEOF {
                        continuation.resume(returning: Data())
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
        }

        guard let connection, !isClosed else {
            throw MailNetworkError.disconnected
        }

        return try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var resumed = false

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                lock.lock()
                let shouldResume = !resumed
                resumed = true
                lock.unlock()
                if shouldResume {
                    continuation.resume(throwing: MailNetworkError.timeout)
                }
            }

            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                timer.cancel()
                lock.lock()
                let shouldResume = !resumed
                resumed = true
                lock.unlock()
                guard shouldResume else { return }

                if let error {
                    continuation.resume(throwing: MailNetworkError.connectionFailed(error.localizedDescription))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: Data())
                } else {
                    continuation.resume(returning: Data())
                }
            }

            timer.resume()
        }
    }

    func close() {
        isClosed = true
        connection?.cancel()
        connection = nil
        streamTask?.closeRead()
        streamTask?.closeWrite()
        streamTask = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
    }
}
