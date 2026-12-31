import Darwin
import Foundation

public struct BrokerFetchPayload: Codable, Sendable {
    public var url: String
    public var method: String
    public var headers: [HTTPHeaderPair]
    public var body: String?
    public var allowHTTPLocalhost: Bool

    public init(
        url: String,
        method: String,
        headers: [HTTPHeaderPair],
        body: String?,
        allowHTTPLocalhost: Bool
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.allowHTTPLocalhost = allowHTTPLocalhost
    }
}

public struct BrokerSetPayload: Codable, Sendable {
    public var key: String
    public var value: String?
    public var envName: String?
    public var category: String?
    public var tags: [String]?
    public var note: String?
    public var agentEnabled: Bool?
    public var allowPlainRead: Bool?
    public var allowedDomains: [String]?
    public var requireApproval: Bool?

    public init(
        key: String,
        value: String? = nil,
        envName: String? = nil,
        category: String? = nil,
        tags: [String]? = nil,
        note: String? = nil,
        agentEnabled: Bool? = nil,
        allowPlainRead: Bool? = nil,
        allowedDomains: [String]? = nil,
        requireApproval: Bool? = nil
    ) {
        self.key = key
        self.value = value
        self.envName = envName
        self.category = category
        self.tags = tags
        self.note = note
        self.agentEnabled = agentEnabled
        self.allowPlainRead = allowPlainRead
        self.allowedDomains = allowedDomains
        self.requireApproval = requireApproval
    }
}

public struct BrokerDotEnvPayload: Codable, Sendable {
    public var outputPath: String
    public var mappings: [DotEnvMapping]
    public var templateContent: String?
    public var merge: Bool

    public init(
        outputPath: String,
        mappings: [DotEnvMapping] = [],
        templateContent: String? = nil,
        merge: Bool = false
    ) {
        self.outputPath = outputPath
        self.mappings = mappings
        self.templateContent = templateContent
        self.merge = merge
    }
}

public struct BrokerImportEnvItem: Codable, Equatable, Sendable {
    public var key: String
    public var envName: String
    public var value: String

    public init(key: String, envName: String, value: String) {
        self.key = key
        self.envName = envName
        self.value = value
    }
}

public struct BrokerImportEnvPayload: Codable, Sendable {
    public var items: [BrokerImportEnvItem]
    public var category: String
    public var tags: [String]
    public var note: String
    public var agentEnabled: Bool
    public var allowPlainRead: Bool
    public var requireApproval: Bool

    public init(
        items: [BrokerImportEnvItem],
        category: String = "",
        tags: [String] = [],
        note: String = "",
        agentEnabled: Bool = true,
        allowPlainRead: Bool = false,
        requireApproval: Bool = false
    ) {
        self.items = items
        self.category = category
        self.tags = tags
        self.note = note
        self.agentEnabled = agentEnabled
        self.allowPlainRead = allowPlainRead
        self.requireApproval = requireApproval
    }
}

public struct BrokerRequest: Codable, Sendable {
    public var action: String // "run", "fetch", "set", "get", "dotenv", or "import-env"
    public var keys: [String]
    public var envMappings: [EnvMapping]?
    public var envFileContent: String?
    public var command: [String]?
    public var fetchRequest: BrokerFetchPayload?
    public var setRequest: BrokerSetPayload?
    public var dotEnvRequest: BrokerDotEnvPayload?
    public var importEnvRequest: BrokerImportEnvPayload?

    public init(
        action: String,
        keys: [String],
        envMappings: [EnvMapping]? = nil,
        envFileContent: String? = nil,
        command: [String]? = nil,
        fetchRequest: BrokerFetchPayload? = nil,
        setRequest: BrokerSetPayload? = nil,
        dotEnvRequest: BrokerDotEnvPayload? = nil,
        importEnvRequest: BrokerImportEnvPayload? = nil
    ) {
        self.action = action
        self.keys = keys
        self.envMappings = envMappings
        self.envFileContent = envFileContent
        self.command = command
        self.fetchRequest = fetchRequest
        self.setRequest = setRequest
        self.dotEnvRequest = dotEnvRequest
        self.importEnvRequest = importEnvRequest
    }
}

public struct BrokerResponse: Codable, Sendable {
    public var ok: Bool
    public var exitCode: Int32?
    public var statusCode: Int?
    public var headers: [String: String]?
    public var stdout: String?
    public var stderr: String?
    public var value: String?
    public var error: String?

    public init(
        ok: Bool,
        exitCode: Int32? = nil,
        statusCode: Int? = nil,
        headers: [String: String]? = nil,
        stdout: String? = nil,
        stderr: String? = nil,
        value: String? = nil,
        error: String? = nil
    ) {
        self.ok = ok
        self.exitCode = exitCode
        self.statusCode = statusCode
        self.headers = headers
        self.stdout = stdout
        self.stderr = stderr
        self.value = value
        self.error = error
    }

    public static func failure(_ message: String) -> BrokerResponse {
        BrokerResponse(ok: false, error: message)
    }
}

public enum BrokerClient {
    public static func send(request: BrokerRequest, socketURL: URL) -> BrokerResponse? {
        let path = socketURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            return nil
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            pathBytes.withUnsafeBytes { src in
                rawBuffer.copyBytes(from: src.prefix(maxLen))
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            return nil
        }

        guard var payload = try? JSONEncoder().encode(request) else {
            return .failure("无法编码代理请求")
        }
        payload.append(0x0A) // newline delimiter

        guard writeAll(fd: fd, data: payload) else {
            return .failure("发送代理请求失败")
        }
        Darwin.shutdown(fd, SHUT_WR)

        let responseData = readAll(fd: fd)
        guard !responseData.isEmpty else {
            return .failure("代理未返回响应")
        }
        guard let response = try? JSONDecoder().decode(BrokerResponse.self, from: responseData) else {
            return .failure("无法解析代理响应")
        }
        return response
    }
}

public final class BrokerServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (BrokerRequest) async -> BrokerResponse

    private let socketURL: URL
    private let handler: RequestHandler
    private let lock = NSLock()
    private var listenFd: Int32 = -1
    private var isRunning = false

    public init(socketURL: URL, handler: @escaping RequestHandler) {
        self.socketURL = socketURL
        self.handler = handler
    }

    public func start() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return }

        // Prevent broken client sockets from crashing the GUI process.
        Darwin.signal(SIGPIPE, SIG_IGN)

        let dirURL = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dirURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let path = socketURL.path
        Darwin.unlink(path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw KeyBoxError.brokerError("创建 Unix Socket 失败 (errno: \(errno))")
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            Darwin.close(fd)
            throw KeyBoxError.brokerError("Socket 路径过长：\(path)")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            pathBytes.withUnsafeBytes { src in
                rawBuffer.copyBytes(from: src.prefix(maxLen))
            }
        }

        let oldUmask = Darwin.umask(0o177)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        Darwin.umask(oldUmask)

        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw KeyBoxError.brokerError("绑定 Unix Socket 失败 (errno: \(err))")
        }
        Darwin.chmod(path, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            Darwin.unlink(path)
            throw KeyBoxError.brokerError("监听 Unix Socket 失败 (errno: \(err))")
        }

        listenFd = fd
        isRunning = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop(listenFd: fd)
        }
    }

    public func stop() {
        lock.lock()
        let fd = listenFd
        listenFd = -1
        isRunning = false
        lock.unlock()

        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        Darwin.unlink(socketURL.path)
    }

    deinit {
        stop()
    }

    private func acceptLoop(listenFd: Int32) {
        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFd, sockPtr, &clientLen)
                }
            }

            if clientFd < 0 {
                if errno == EINTR { continue }
                break
            }

            // Strictly verify peer effective UID matches current user.
            var euid: uid_t = 0
            var egid: gid_t = 0
            if Darwin.getpeereid(clientFd, &euid, &egid) != 0 || euid != Darwin.getuid() {
                Darwin.close(clientFd)
                continue
            }

            let handler = self.handler
            DispatchQueue.global(qos: .userInitiated).async {
                defer { Darwin.close(clientFd) }
                let requestData = readUntilNewline(fd: clientFd, maxBytes: 16 * 1024 * 1024)
                guard !requestData.isEmpty,
                      let request = try? JSONDecoder().decode(BrokerRequest.self, from: requestData)
                else {
                    Self.sendResponse(.failure("无效的代理请求格式"), to: clientFd)
                    return
                }

                let semaphore = DispatchSemaphore(value: 0)
                final class Box: @unchecked Sendable {
                    var response = BrokerResponse.failure("代理未完成请求")
                }
                let box = Box()

                Task {
                    box.response = await handler(request)
                    semaphore.signal()
                }
                semaphore.wait()

                Self.sendResponse(box.response, to: clientFd)
            }
        }
    }

    private static func sendResponse(_ response: BrokerResponse, to fd: Int32) {
        guard var data = try? JSONEncoder().encode(response) else { return }
        data.append(0x0A)
        _ = writeAll(fd: fd, data: data)
    }
}

private func writeAll(fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return true }
        var total = 0
        while total < data.count {
            let written = Darwin.write(fd, base.advanced(by: total), data.count - total)
            if written <= 0 {
                if written < 0 && errno == EINTR { continue }
                return false
            }
            total += written
        }
        return true
    }
}

private func readAll(fd: Int32, maxBytes: Int = 32 * 1024 * 1024) -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 16 * 1024)
    while result.count < maxBytes {
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count == 0 { break }
        if count < 0 {
            if errno == EINTR { continue }
            break
        }
        result.append(contentsOf: buffer.prefix(count))
    }
    return result
}

private func readUntilNewline(fd: Int32, maxBytes: Int) -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while result.count < maxBytes {
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count == 0 { break }
        if count < 0 {
            if errno == EINTR { continue }
            break
        }
        if let newlineIndex = buffer.prefix(count).firstIndex(of: 0x0A) {
            result.append(contentsOf: buffer.prefix(newlineIndex))
            break
        }
        result.append(contentsOf: buffer.prefix(count))
    }
    return result
}
