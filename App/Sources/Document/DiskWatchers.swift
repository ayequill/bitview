import Foundation

/// Watches one file for writes, deletion and renaming.
@MainActor
final class FileWatcher {
    private let source: any DispatchSourceFileSystemObject

    /// `onChange` receives where the watched file is now, which differs after a move.
    init?(_ url: URL, onChange: @escaping @MainActor (URL?) -> Void) {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        source.setEventHandler {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            let found = fcntl(descriptor, F_GETPATH, &buffer) == 0
            let current = found
                ? URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
                : nil
            MainActor.assumeIsolated { onChange(current) }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    deinit {
        source.cancel()
    }
}

/// Watches a folder and everything below it.
@MainActor
final class TreeWatcher {
    private final class Handler {
        let call: @MainActor () -> Void
        init(_ call: @escaping @MainActor () -> Void) { self.call = call }
    }

    private nonisolated(unsafe) let stream: FSEventStreamRef

    init?(_ folder: URL, onChange: @escaping @MainActor () -> Void) {
        let handler = Unmanaged.passRetained(Handler(onChange))
        var context = FSEventStreamContext(
            version: 0, info: handler.toOpaque(), retain: nil,
            release: { info in
                if let info { Unmanaged<AnyObject>.fromOpaque(info).release() }
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            // The stream delivers on the main queue.
            MainActor.assumeIsolated { Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().call() }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        else {
            handler.release()
            return nil
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
