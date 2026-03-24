import Foundation

// tempest-hook <event_type> <socket_path>
// Reads JSON from stdin, injects event_type and pid, sends to socket.
// Always exits 0 — must never block Claude.

guard CommandLine.arguments.count >= 3 else {
    exit(0)
}

let eventType = CommandLine.arguments[1]
let socketPath = CommandLine.arguments[2]

// Quick-exit if socket doesn't exist
guard FileManager.default.fileExists(atPath: socketPath) else {
    exit(0)
}

// Read stdin
let stdinData = FileHandle.standardInput.readDataToEndOfFile()
var payload: [String: Any] = [:]

if !stdinData.isEmpty,
   let parsed = try? JSONSerialization.jsonObject(with: stdinData) as? [String: Any] {
    payload = parsed
}

// Inject event_type and pid
payload["event_type"] = eventType
// Hooks are invoked as child processes of Claude, so getppid() gives us Claude's PID
payload["pid"] = getppid()

// Serialize
guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
      var jsonString = String(data: jsonData, encoding: .utf8) else {
    exit(0)
}
jsonString += "\n"

// Connect to socket and send
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { exit(0) }
defer { close(fd) }

var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
    socketPath.withCString { cstr in
        _ = memcpy(ptr, cstr, min(socketPath.utf8.count, MemoryLayout.size(ofValue: ptr.pointee)))
    }
}

let connectResult = withUnsafePointer(to: &addr) { ptr in
    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard connectResult == 0 else { exit(0) }

_ = jsonString.withCString { ptr in
    write(fd, ptr, jsonString.utf8.count)
}

exit(0)
