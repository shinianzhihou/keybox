import Foundation

public enum SecurityPolicy {
    public static func normalizeHost(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    public static func matchesDomain(host rawHost: String, pattern rawPattern: String) -> Bool {
        let host = normalizeHost(rawHost)
        let pattern = normalizeHost(rawPattern)
        guard !host.isEmpty, !pattern.isEmpty else { return false }

        if pattern.hasPrefix("*.") {
            let suffix = String(pattern.dropFirst(2))
            guard !suffix.isEmpty, !suffix.contains("*") else { return false }
            return host != suffix && host.hasSuffix("." + suffix)
        }
        if pattern.contains("*") {
            return false
        }
        return host == pattern
    }

    public static func validateAgentAccess(entry: SecretEntry) throws {
        guard entry.agentEnabled else {
            throw KeyBoxError.agentAccessDenied(entry.key)
        }
    }

    public static func validateAgentAccess(indexEntry: IndexEntry) throws {
        guard indexEntry.agentEnabled else {
            throw KeyBoxError.agentAccessDenied(indexEntry.key)
        }
    }

    public static func validatePlainRead(entry: SecretEntry) throws {
        try validateAgentAccess(entry: entry)
        guard entry.allowPlainRead else {
            throw KeyBoxError.plainReadDenied(entry.key)
        }
    }

    public static func validatePlainRead(indexEntry: IndexEntry) throws {
        try validateAgentAccess(indexEntry: indexEntry)
        guard indexEntry.allowPlainRead else {
            throw KeyBoxError.plainReadDenied(indexEntry.key)
        }
    }

    public static func validateFetchURL(
        _ url: URL,
        allowedDomainsByKey: [(key: String, domains: [String])],
        allowHTTPLocalhost: Bool
    ) throws {
        guard let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw KeyBoxError.invalidURL(url.absoluteString)
        }
        guard let rawHost = url.host, !rawHost.isEmpty else {
            throw KeyBoxError.invalidURL(url.absoluteString)
        }
        let host = normalizeHost(rawHost)

        let isLocalhostHTTP = allowHTTPLocalhost && scheme == "http" && (host == "localhost" || host == "127.0.0.1")
        guard scheme == "https" || isLocalhostHTTP else {
            throw KeyBoxError.insecureScheme(scheme)
        }

        for item in allowedDomainsByKey {
            let allowed = item.domains.contains { matchesDomain(host: host, pattern: $0) }
            if !allowed {
                throw KeyBoxError.domainNotAllowed(key: item.key, host: host)
            }
        }
    }

    public static func validateFetchURL(
        _ url: URL,
        for entries: [SecretEntry],
        allowHTTPLocalhost: Bool
    ) throws {
        for entry in entries {
            try validateAgentAccess(entry: entry)
        }
        try validateFetchURL(
            url,
            allowedDomainsByKey: entries.map { ($0.key, $0.allowedDomains) },
            allowHTTPLocalhost: allowHTTPLocalhost
        )
    }

    public static func validateFetchURL(
        _ url: URL,
        forIndexEntries entries: [IndexEntry],
        allowHTTPLocalhost: Bool
    ) throws {
        for entry in entries {
            try validateAgentAccess(indexEntry: entry)
        }
        try validateFetchURL(
            url,
            allowedDomainsByKey: entries.map { ($0.key, $0.allowedDomains) },
            allowHTTPLocalhost: allowHTTPLocalhost
        )
    }
}

public enum SecretRedactor {
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public static func redact(_ input: String, secrets: [String: String]) -> String {
        guard !input.isEmpty, !secrets.isEmpty else { return input }

        var needles: [(needle: String, replacement: String)] = []
        for (key, value) in secrets {
            guard value.count >= 4 else { continue }
            let replacement = "[REDACTED:\(key)]"

            var forms = Set<String>()
            forms.insert(value)

            if let queryEncoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               queryEncoded != value {
                forms.insert(queryEncoded)
            }
            if let strictEncoded = value.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved),
               strictEncoded != value {
                forms.insert(strictEncoded)
            }
            let base64Encoded = Data(value.utf8).base64EncodedString()
            if base64Encoded != value {
                forms.insert(base64Encoded)
            }

            for form in forms where form.count >= 4 {
                needles.append((form, replacement))
            }
        }

        // Replace longest variants first so partial overlaps don't leak leftovers.
        needles.sort { $0.needle.count > $1.needle.count }

        var output = input
        for item in needles {
            if output.contains(item.needle) {
                output = output.replacingOccurrences(of: item.needle, with: item.replacement)
            }
        }
        return output
    }
}
