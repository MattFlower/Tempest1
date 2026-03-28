import Foundation

// MARK: - HTTPRequest

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: String?

    /// Parses raw HTTP request data into an HTTPRequest.
    /// Returns nil if the data cannot be parsed as a valid HTTP request.
    static func parse(_ data: Data) -> HTTPRequest? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }

        // Split headers from body on the blank line
        let parts = raw.components(separatedBy: "\r\n\r\n")
        guard let headerSection = parts.first else { return nil }

        let headerLines = headerSection.components(separatedBy: "\r\n")
        guard let requestLine = headerLines.first else { return nil }

        // Parse request line: METHOD PATH HTTP/x.x
        let requestParts = requestLine.components(separatedBy: " ")
        guard requestParts.count >= 2 else { return nil }
        let method = requestParts[0]
        let path = requestParts[1]

        // Parse headers
        var headers: [String: String] = [:]
        for line in headerLines.dropFirst() {
            guard !line.isEmpty else { continue }
            if let colonIndex = line.firstIndex(of: ":") {
                let key = String(line[line.startIndex..<colonIndex]).trimmingCharacters(in: .whitespaces)
                let value = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }

        // Extract body if present
        let body: String?
        if parts.count > 1 {
            let rawBody = parts.dropFirst().joined(separator: "\r\n\r\n")
            body = rawBody.isEmpty ? nil : rawBody
        } else {
            body = nil
        }

        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }
}

// MARK: - HTTPResponse

struct HTTPResponse: Sendable {
    let statusCode: Int
    let statusText: String
    let headers: [String: String]
    let body: String

    static func ok(body: String) -> HTTPResponse {
        HTTPResponse(
            statusCode: 200,
            statusText: "OK",
            headers: [
                "Content-Type": "text/plain",
                "Content-Length": "\(body.utf8.count)",
            ],
            body: body
        )
    }

    static func notFound() -> HTTPResponse {
        let body = "Not Found"
        return HTTPResponse(
            statusCode: 404,
            statusText: "Not Found",
            headers: [
                "Content-Type": "text/plain",
                "Content-Length": "\(body.utf8.count)",
            ],
            body: body
        )
    }

    /// Returns response headers for an SSE stream — no Content-Length since the stream stays open.
    static func sseHeaders() -> HTTPResponse {
        HTTPResponse(
            statusCode: 200,
            statusText: "OK",
            headers: [
                "Content-Type": "text/event-stream",
                "Cache-Control": "no-cache",
                "Connection": "keep-alive",
            ],
            body: ""
        )
    }

    func serialize() -> String {
        var result = "HTTP/1.1 \(statusCode) \(statusText)\r\n"
        for (key, value) in headers {
            result += "\(key): \(value)\r\n"
        }
        result += "\r\n"
        result += body
        return result
    }
}

// MARK: - DraftPostBody

struct DraftPostBody: Codable, Sendable {
    let nodeID: String
    let replyText: String
    let hasCodeChange: Bool
    let commitDescription: String?
    let commitRef: String?

    enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case replyText = "reply_text"
        case hasCodeChange = "has_code_change"
        case commitDescription = "commit_description"
        case commitRef = "commit_ref"
    }
}

// MARK: - PRSocketServerError

enum PRSocketServerError: Error {
    case socketCreationFailed
    case bindFailed
    case listenFailed
    case socketPathTooLong
}

// MARK: - PRSocketServer

/// HTTP server over a Unix domain socket for bidirectional communication with channel servers.
/// NOT @MainActor — this class works with GCD queues and raw sockets.
/// The onDraftReceived callback is dispatched to the MainActor via Task.
final class PRSocketServer: @unchecked Sendable {
    let socketPath: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    /// Callback invoked on the MainActor when a draft POST arrives.
    var onDraftReceived: (@MainActor @Sendable (String, DraftPostBody) -> Void)?

    /// Active SSE client file descriptors keyed by workspace name.
    private var sseClients: [String: [Int32]] = [:]
    private let sseClientsLock = NSLock()

    init(socketPath: String = "\(NSHomeDirectory())/.tempest/pr-channel.sock") {
        self.socketPath = socketPath
    }

    // MARK: - Lifecycle

    func start() throws {
        // Ensure the parent directory exists
        let dir = (socketPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        // Clean up any stale socket
        unlink(socketPath)

        // Create socket
        serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            throw PRSocketServerError.socketCreationFailed
        }

        // Bind
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketPath.utf8
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(serverFD)
            throw PRSocketServerError.socketPathTooLong
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            socketPath.withCString { cstr in
                _ = memcpy(ptr, cstr, pathBytes.count + 1)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(serverFD)
            throw PRSocketServerError.bindFailed
        }

        // Restrict socket to owner only (0600)
        chmod(socketPath, 0o600)

        // Listen
        guard listen(serverFD, 5) == 0 else {
            Darwin.close(serverFD)
            throw PRSocketServerError.listenFailed
        }

        // Set non-blocking
        let flags = fcntl(serverFD, F_GETFL)
        _ = fcntl(serverFD, F_SETFL, flags | O_NONBLOCK)

        let capturedFD = serverFD
        let capturedPath = socketPath

        let source = DispatchSource.makeReadSource(fileDescriptor: capturedFD, queue: .global())
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.acceptConnection(serverFD: capturedFD)
        }
        source.setCancelHandler {
            Darwin.close(capturedFD)
            unlink(capturedPath)
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        // Close all SSE clients
        sseClientsLock.lock()
        let allFDs = sseClients.values.flatMap { $0 }
        sseClients.removeAll()
        sseClientsLock.unlock()

        for fd in allFDs {
            Darwin.close(fd)
        }

        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
    }

    // MARK: - SSE

    /// Push a Server-Sent Event to all connected clients for the given workspace.
    func sendEvent(workspace: String, event: String, data: String) {
        let message = Self.formatSSE(event: event, data: data)
        let messageData = Data(message.utf8)

        sseClientsLock.lock()
        let fds = sseClients[workspace] ?? []
        sseClientsLock.unlock()

        var deadFDs: [Int32] = []
        for fd in fds {
            let result = messageData.withUnsafeBytes { ptr in
                write(fd, ptr.baseAddress!, messageData.count)
            }
            if result <= 0 {
                deadFDs.append(fd)
            }
        }

        if !deadFDs.isEmpty {
            sseClientsLock.lock()
            var current = sseClients[workspace] ?? []
            current.removeAll { deadFDs.contains($0) }
            sseClients[workspace] = current.isEmpty ? nil : current
            sseClientsLock.unlock()

            for fd in deadFDs {
                Darwin.close(fd)
            }
        }
    }

    // MARK: - Static helpers

    /// Extracts the workspace name from a URL path of the form /workspace/{name}/...
    static func extractWorkspace(from path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        // Expect ["workspace", "{name}", ...]
        guard components.count >= 2, components[0] == "workspace" else { return nil }
        return String(components[1])
    }

    /// Formats a Server-Sent Events message.
    static func formatSSE(event: String, data: String) -> String {
        "event: \(event)\ndata: \(data)\n\n"
    }

    // MARK: - Private: connection handling

    private func acceptConnection(serverFD: Int32) {
        let clientFD = accept(serverFD, nil, nil)
        guard clientFD >= 0 else { return }

        // Handle each connection on the global queue so accept loop stays unblocked
        DispatchQueue.global().async { [weak self] in
            self?.handleConnection(clientFD: clientFD)
        }
    }

    private func handleConnection(clientFD: Int32) {
        // Set a receive timeout so initial read doesn't block forever
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        // Read the HTTP request
        var buffer = Data()
        let chunkSize = 4096
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { chunk.deallocate() }

        // Read until we have a complete HTTP request (headers terminated by \r\n\r\n)
        while true {
            let bytesRead = read(clientFD, chunk, chunkSize)
            if bytesRead <= 0 { break }
            buffer.append(chunk, count: bytesRead)
            // For POST we also need the body; stop once we have headers + declared content length
            if buffer.contains(Data("\r\n\r\n".utf8)) {
                if let request = HTTPRequest.parse(buffer) {
                    if let contentLengthStr = request.headers["Content-Length"],
                       let contentLength = Int(contentLengthStr) {
                        let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))!.upperBound
                        let bodyLength = buffer.count - headerEnd
                        if bodyLength >= contentLength { break }
                        // Need more body data — continue reading
                    } else {
                        break
                    }
                } else {
                    break
                }
            }
        }

        guard !buffer.isEmpty, let request = HTTPRequest.parse(buffer) else {
            Darwin.close(clientFD)
            return
        }

        routeRequest(request, clientFD: clientFD)
    }

    private func routeRequest(_ request: HTTPRequest, clientFD: Int32) {
        guard let workspace = Self.extractWorkspace(from: request.path) else {
            sendResponse(HTTPResponse.notFound(), to: clientFD)
            Darwin.close(clientFD)
            return
        }

        switch request.method {
        case "GET":
            // SSE connection — send headers and keep the socket alive
            let response = HTTPResponse.sseHeaders()
            sendResponse(response, to: clientFD)

            sseClientsLock.lock()
            var clients = sseClients[workspace] ?? []
            clients.append(clientFD)
            sseClients[workspace] = clients
            sseClientsLock.unlock()
            // clientFD is intentionally NOT closed here — it stays open for SSE

        case "POST":
            handleDraftPost(request, workspace: workspace, clientFD: clientFD)

        default:
            sendResponse(HTTPResponse.notFound(), to: clientFD)
            Darwin.close(clientFD)
        }
    }

    private func handleDraftPost(_ request: HTTPRequest, workspace: String, clientFD: Int32) {
        defer { Darwin.close(clientFD) }

        guard
            let bodyString = request.body,
            let bodyData = bodyString.data(using: .utf8),
            let draft = try? JSONDecoder().decode(DraftPostBody.self, from: bodyData)
        else {
            sendResponse(HTTPResponse.notFound(), to: clientFD)
            return
        }

        sendResponse(HTTPResponse.ok(body: "accepted"), to: clientFD)

        let capturedCallback = onDraftReceived
        let capturedWorkspace = workspace
        let capturedDraft = draft
        Task { @MainActor in
            capturedCallback?(capturedWorkspace, capturedDraft)
        }
    }

    private func sendResponse(_ response: HTTPResponse, to fd: Int32) {
        let data = Data(response.serialize().utf8)
        data.withUnsafeBytes { ptr in
            _ = write(fd, ptr.baseAddress!, data.count)
        }
    }
}
