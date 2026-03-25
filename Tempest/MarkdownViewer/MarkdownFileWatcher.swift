import Foundation

enum FileWatcherEvent {
    case modified
    case deleted
}

class MarkdownFileWatcher {
    private let path: String
    private let onChange: (FileWatcherEvent) -> Void
    private var source: DispatchSourceFileSystemObject?

    init(path: String, onChange: @escaping (FileWatcherEvent) -> Void) {
        self.path = path
        self.onChange = onChange
    }

    func start() {
        stop()
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            onChange(.deleted)
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.onChange(.deleted)
                self.stop()
            } else if flags.contains(.write) {
                self.onChange(.modified)
            }
        }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    deinit { stop() }
}
