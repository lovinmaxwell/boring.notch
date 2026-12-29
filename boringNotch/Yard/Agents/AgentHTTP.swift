//
//  AgentHTTP.swift
//  Notchyard
//
//  The few bits of HTTP/1.1 the hook script speaks (one POST per connection), and the
//  checks every request has to pass before the app looks at its body.
//

import Foundation

struct AgentHTTPRequest: Equatable, Sendable {
    let method: String
    let path: String
    /// Header names are lowercased.
    let headers: [String: String]
    let body: Data
}

enum AgentHTTPParseResult: Equatable, Sendable {
    case incomplete
    case invalid
    case complete(AgentHTTPRequest)
}

enum AgentHTTP {
    static let maximumHeaderSize = 16 * 1024

    /// Parses `buffer` (everything received so far on one connection).
    static func parse(_ buffer: Data, maximumBodySize: Int = AgentHookEvent.maximumBodySize) -> AgentHTTPParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = buffer.range(of: separator) else {
            return buffer.count > maximumHeaderSize ? .invalid : .incomplete
        }
        guard end.lowerBound - buffer.startIndex <= maximumHeaderSize,
              let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8)
        else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { return .invalid }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let rest = buffer[end.upperBound...]
        let body: Data
        if headers["transfer-encoding"]?.lowercased() == "chunked" {
            switch decodeChunked(Data(rest), maximumSize: maximumBodySize) {
            case .incomplete: return .incomplete
            case .invalid: return .invalid
            case .complete(let decoded): body = decoded
            }
        } else if let lengthText = headers["content-length"] {
            guard let length = Int(lengthText), length >= 0, length <= maximumBodySize else { return .invalid }
            guard rest.count >= length else { return .incomplete }
            body = Data(rest.prefix(length))
        } else {
            body = Data()
        }
        return .complete(AgentHTTPRequest(
            method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: body
        ))
    }

    private enum ChunkResult { case incomplete, invalid, complete(Data) }

    private static func decodeChunked(_ data: Data, maximumSize: Int) -> ChunkResult {
        var body = Data()
        var index = data.startIndex
        let lineEnd = Data("\r\n".utf8)
        while true {
            guard let sizeEnd = data.range(of: lineEnd, in: index..<data.endIndex) else { return .incomplete }
            guard let sizeLine = String(data: data[index..<sizeEnd.lowerBound], encoding: .ascii),
                  let size = Int(sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "", radix: 16),
                  size >= 0
            else { return .invalid }
            index = sizeEnd.upperBound
            if size == 0 { return .complete(body) }
            guard body.count + size <= maximumSize else { return .invalid }
            guard data.endIndex - index >= size + 2 else { return .incomplete }
            body.append(data[index..<(index + size)])
            index += size + 2
        }
    }

    static func response(status: Int, body: Data = Data()) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        default: reason = "Error"
        }
        var data = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

/// The checks a hook request must pass: the per-install token, and the shape of a request
/// from the hook script rather than from a web page (no `Origin`, a loopback `Host`).
enum AgentHookAuth {
    enum Route: Equatable {
        case hook(AgentHookAgent, event: String)
        /// Claude Code's status line input, from the forwarder.
        case statusLine
    }

    static func authorize(_ request: AgentHTTPRequest, token: String, port: Int) -> Bool {
        guard AgentHookConfig.isValidToken(token), request.method == "POST",
              request.headers["origin"] == nil,
              let host = request.headers["host"],
              host == "127.0.0.1:\(port)" || host == "localhost:\(port)",
              let authorization = request.headers["authorization"]
        else { return false }
        return constantTimeEquals(authorization, "Bearer \(token)")
    }

    static func route(for path: String) -> Route? {
        if path == "/v1/status/claude" { return .statusLine }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0].isEmpty, parts[1] == "v1", parts[2] == "hooks",
              let agent = AgentHookAgent(rawValue: String(parts[3])),
              AgentHookEvent.isValidEventName(String(parts[4]))
        else { return nil }
        return .hook(agent, event: String(parts[4]))
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        var difference = UInt8(a.count == b.count ? 0 : 1)
        for index in 0..<max(a.count, b.count) {
            difference |= (index < a.count ? a[index] : 0) ^ (index < b.count ? b[index] : 0)
        }
        return difference == 0
    }

    /// The script's `X-Agent-*` headers, kept only when they look like what they claim.
    static func host(from headers: [String: String]) -> AgentHost {
        func clean(_ value: String?, allowed: (Character) -> Bool) -> String? {
            guard let value, !value.isEmpty, value.count <= 200, value.allSatisfy(allowed) else { return nil }
            return value
        }
        let identifierCharacter: (Character) -> Bool = { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }
        return AgentHost(
            tty: clean(headers["x-agent-tty"], allowed: { $0.isASCII && ($0.isLetter || $0.isNumber) }),
            bundleIdentifier: clean(headers["x-agent-host"], allowed: identifierCharacter),
            termProgram: clean(headers["x-agent-term"], allowed: identifierCharacter)
        )
    }
}
