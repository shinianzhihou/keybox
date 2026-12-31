import Foundation

public struct EnvMapping: Codable, Equatable, Sendable {
    public var envName: String
    public var keyName: String

    public init(envName: String, keyName: String) {
        self.envName = envName
        self.keyName = keyName
    }
}

public struct HTTPHeaderPair: Codable, Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public enum BlindExecutor {
    private static let placeholderRegex = try! NSRegularExpression(pattern: "\\{\\{([A-Za-z0-9_.-]+)\\}\\}")

    public static func runCommand(
        command: [String],
        envMappings: [EnvMapping],
        secrets: [String: String],
        literalEnv: [String: String] = [:]
    ) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        guard !command.isEmpty else {
            throw KeyBoxError.invalidArgument("缺少要执行的命令。用法：keybox run --key <KEY> -- <command> [args...]")
        }

        var environment = ProcessInfo.processInfo.environment
        for (k, v) in literalEnv {
            environment[k] = v
        }
        for mapping in envMappings {
            guard let secretValue = secrets[mapping.keyName] else {
                throw KeyBoxError.keyNotFound(mapping.keyName)
            }
            environment[mapping.envName] = secretValue
        }

        let process = Process()
        let first = command[0]
        if first.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: first)
            process.arguments = Array(command.dropFirst())
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = command
        }
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let stdoutBox = DataBox()
        let stderrBox = DataBox()

        do {
            try process.run()
        } catch {
            throw KeyBoxError.ioError("启动命令失败：\(error.localizedDescription)")
        }

        // Read both pipes concurrently to prevent deadlocks when buffers fill.
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        let rawStdout = String(data: stdoutBox.data, encoding: .utf8) ?? String(decoding: stdoutBox.data, as: UTF8.self)
        let rawStderr = String(data: stderrBox.data, encoding: .utf8) ?? String(decoding: stderrBox.data, as: UTF8.self)

        return (
            exitCode: process.terminationStatus,
            stdout: SecretRedactor.redact(rawStdout, secrets: secrets),
            stderr: SecretRedactor.redact(rawStderr, secrets: secrets)
        )
    }

    public static func injectPlaceholders(into text: String, secrets: [String: String]) throws -> String {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = placeholderRegex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else { return text }

        var result = text
        // Replace in reverse order to preserve match offsets.
        for match in matches.reversed() {
            let nameRange = match.range(at: 1)
            let keyName = nsText.substring(with: nameRange)
            guard let secretValue = secrets[keyName] else {
                throw KeyBoxError.unknownPlaceholder(keyName)
            }
            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: secretValue)
            }
        }
        return result
    }

    public static func performFetch(
        url: URL,
        method: String,
        headers: [HTTPHeaderPair],
        body: String?,
        secrets: [String: String],
        allowedEntries: [SecretEntry],
        allowHTTPLocalhost: Bool
    ) throws -> (statusCode: Int, headers: [String: String], body: String) {
        try SecurityPolicy.validateFetchURL(url, for: allowedEntries, allowHTTPLocalhost: allowHTTPLocalhost)

        // Inject placeholders in URL, headers, and body.
        let injectedURLString = try injectPlaceholders(into: url.absoluteString, secrets: secrets)
        guard let injectedURL = URL(string: injectedURLString) else {
            throw KeyBoxError.invalidURL(injectedURLString)
        }
        // Re-validate final URL after placeholder substitution (defense in depth).
        try SecurityPolicy.validateFetchURL(injectedURL, for: allowedEntries, allowHTTPLocalhost: allowHTTPLocalhost)

        var request = URLRequest(url: injectedURL)
        request.httpMethod = method.uppercased()
        request.timeoutInterval = 30

        for header in headers {
            let injectedValue = try injectPlaceholders(into: header.value, secrets: secrets)
            request.addValue(injectedValue, forHTTPHeaderField: header.name)
        }

        if let body {
            let injectedBody = try injectPlaceholders(into: body, secrets: secrets)
            request.httpBody = Data(injectedBody.utf8)
        }

        let delegate = PolicyRedirectDelegate(
            allowedEntries: allowedEntries,
            allowHTTPLocalhost: allowHTTPLocalhost
        )
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let semaphore = DispatchSemaphore(value: 0)
        final class ResultBox: @unchecked Sendable {
            var data: Data?
            var response: URLResponse?
            var error: Error?
        }
        let box = ResultBox()

        let task = session.dataTask(with: request) { data, response, error in
            box.data = data
            box.response = response
            box.error = error
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()

        if let redirectError = delegate.blockedError {
            throw redirectError
        }
        if let error = box.error {
            let redactedMsg = SecretRedactor.redact(error.localizedDescription, secrets: secrets)
            throw KeyBoxError.ioError("HTTP 请求失败：\(redactedMsg)")
        }
        guard let httpResponse = box.response as? HTTPURLResponse else {
            throw KeyBoxError.ioError("未收到有效的 HTTP 响应")
        }

        var responseHeaders: [String: String] = [:]
        for (rawKey, rawValue) in httpResponse.allHeaderFields {
            let key = String(describing: rawKey)
            let value = String(describing: rawValue)
            responseHeaders[key] = SecretRedactor.redact(value, secrets: secrets)
        }

        let data = box.data ?? Data()
        let rawBody = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let redactedBody = SecretRedactor.redact(rawBody, secrets: secrets)

        return (statusCode: httpResponse.statusCode, headers: responseHeaders, body: redactedBody)
    }
}

private final class PolicyRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowedEntries: [SecretEntry]
    private let allowHTTPLocalhost: Bool
    private let lock = NSLock()
    private var _blockedError: Error?

    var blockedError: Error? {
        lock.lock()
        defer { lock.unlock() }
        return _blockedError
    }

    init(allowedEntries: [SecretEntry], allowHTTPLocalhost: Bool) {
        self.allowedEntries = allowedEntries
        self.allowHTTPLocalhost = allowHTTPLocalhost
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url else {
            completionHandler(nil)
            return
        }
        do {
            try SecurityPolicy.validateFetchURL(targetURL, for: allowedEntries, allowHTTPLocalhost: allowHTTPLocalhost)
            completionHandler(request)
        } catch {
            lock.lock()
            _blockedError = KeyBoxError.redirectBlocked("\(targetURL.absoluteString) (\(error.localizedDescription))")
            lock.unlock()
            completionHandler(nil)
        }
    }
}
