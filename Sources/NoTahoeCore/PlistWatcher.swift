import Foundation

/// Watches `~/Library/Preferences` and `/Library/Preferences` for plist changes using
/// `DispatchSource` file-system object monitoring plus a periodic fallback timer.
public final class PlistWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.bomshankamachines.NoTahoe.PlistWatcher", qos: .utility)
    private var directorySources: [DispatchSourceFileSystemObject] = []
    private var fallbackTimer: DispatchSourceTimer?
    private var debounceWorkItem: DispatchWorkItem?
    private let onChange: @Sendable () -> Void
    private let fallbackInterval: TimeInterval

    public init(
        fallbackInterval: TimeInterval = 60,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.fallbackInterval = fallbackInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopLocked()

            let userPrefsDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Preferences", isDirectory: true)
                .path
            let systemPrefsDir = "/Library/Preferences"

            for path in [userPrefsDir, systemPrefsDir] {
                if let source = self.makeDirectorySource(path: path) {
                    self.directorySources.append(source)
                    source.resume()
                }
            }

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(
                deadline: .now() + self.fallbackInterval,
                repeating: self.fallbackInterval,
                leeway: .seconds(5)
            )
            timer.setEventHandler { [weak self] in
                self?.onChange()
            }
            self.fallbackTimer = timer
            timer.resume()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    private func stopLocked() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil

        fallbackTimer?.cancel()
        fallbackTimer = nil

        for source in directorySources {
            source.cancel()
        }
        directorySources.removeAll()
    }

    private func makeDirectorySource(path: String) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedNotify()
        }

        source.setCancelHandler {
            close(fd)
        }

        return source
    }

    private func scheduleDebouncedNotify() {
        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.onChange()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + 0.4, execute: workItem)
    }
}
