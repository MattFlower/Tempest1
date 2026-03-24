import Foundation

/// Listens on a Unix domain socket for hook events from tempest-hook.
/// NOT @MainActor — this class works with GCD queues and raw sockets.
/// The onEvent callback is dispatched to the MainActor via Task.
final class HookEventListener: @unchecked Sendable {
    private let socketPath: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    init(socketPath: String) {
        self.socketPath = socketPath
    }

    func start(onEvent: @escaping @MainActor @Sendable (HookEvent) -> Void) throws {
        // Clean up stale socket
        unlink(socketPath)

        // Create socket
        serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard serverFD >= 0 else {
            throw HookListenerError.socketCreationFailed
        }

        // Bind
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            socketPath.withCString { cstr in
                _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee)))
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(serverFD)
            throw HookListenerError.bindFailed
        }

        // Listen
        guard listen(serverFD, 5) == 0 else {
            Darwin.close(serverFD)
            throw HookListenerError.listenFailed
        }

        // Set non-blocking
        let flags = fcntl(serverFD, F_GETFL)
        _ = fcntl(serverFD, F_SETFL, flags | O_NONBLOCK)

        let capturedFD = serverFD
        let capturedPath = socketPath

        let source = DispatchSource.makeReadSource(fileDescriptor: capturedFD, queue: .global())
        source.setEventHandler {
            Self.acceptConnection(serverFD: capturedFD) { event in
                Task { @MainActor in
                    onEvent(event)
                }
            }
        }
        source.setCancelHandler {
            Darwin.close(capturedFD)
            unlink(capturedPath)
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
    }

    private static func acceptConnection(serverFD: Int32, deliver: @escaping @Sendable (HookEvent) -> Void) {
        let clientFD = accept(serverFD, nil, nil)
        guard clientFD >= 0 else { return }

        // Set a receive timeout so read() never blocks forever
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var buffer = Data()
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer {
            chunk.deallocate()
            Darwin.close(clientFD)
        }

        while true {
            let bytesRead = read(clientFD, chunk, 4096)
            if bytesRead <= 0 { break }
            buffer.append(chunk, count: bytesRead)
        }

        guard !buffer.isEmpty else { return }

        let decoder = JSONDecoder()
        if let event = try? decoder.decode(HookEvent.self, from: buffer) {
            deliver(event)
        }
    }
}

enum HookListenerError: Error {
    case socketCreationFailed
    case bindFailed
    case listenFailed
}
