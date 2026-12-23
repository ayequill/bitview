import Foundation

/// Watches one file for writes, deletion and renaming.
@MainActor
final class FileWatcher {
    private let source: any DispatchSourceFileSystemObject
    private let descriptor: Int32

    /// Where the watched file is now, which differs after it or a folder above it moved.
    var currentURL: URL? { Self.path(of: descriptor) }

    private nonisolated static func path(of descriptor: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
        return URL(filePath: String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }

    /// `onChange` receives where the watched file is now, which differs after a move.
    init?(_ url: URL, onChange: @escaping @MainActor (URL?) -> Void) {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
        self.descriptor = descriptor
        source.setEventHandler {
            let current = Self.path(of: descriptor)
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

/// Watches a folder and everything below it, or only the folder's own place on disk.
@MainActor
final class TreeWatcher {
    private final class Handler {
        let onlyItsOwnMoves: Bool
        let call: @MainActor () -> Void
        init(onlyItsOwnMoves: Bool, _ call: @escaping @MainActor () -> Void) {
            self.onlyItsOwnMoves = onlyItsOwnMoves
            self.call = call
        }
    }

    private nonisolated(unsafe) let stream: FSEventStreamRef

    init?(_ folder: URL, onlyItsOwnMoves: Bool = false, onChange: @escaping @MainActor () -> Void) {
        let handler = Unmanaged.passRetained(Handler(onlyItsOwnMoves: onlyItsOwnMoves, onChange))
        var context = FSEventStreamContext(
            version: 0, info: handler.toOpaque(), retain: nil,
            release: { @Sendable info in
                if let info { Unmanaged<AnyObject>.fromOpaque(info).release() }
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, _, flags, _ in
            guard let info else { return }
            let watched = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            let rootChanged = UInt32(kFSEventStreamEventFlagRootChanged)
            if watched.onlyItsOwnMoves, !UnsafeBufferPointer(start: flags, count: count).contains(where: {
                $0 & rootChanged != 0
            }) { return }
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
