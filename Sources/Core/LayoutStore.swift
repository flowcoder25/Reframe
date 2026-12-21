import Darwin
import Foundation

struct LayoutStore {
    private let url: URL

    init() {
        self.init(url: URL.applicationSupportDirectory.appending(path: "Reframe Preview/layouts.json"))
    }

    init(url: URL) {
        self.url = url
    }

    private func validate(_ layouts: [Layout]) throws {
        guard Set(layouts.map(\.id)).count == layouts.count,
              layouts.allSatisfy(LayoutEngine.valid) else { throw LayoutError.invalid }
    }

    func load() throws -> [Layout] {
        do {
            let layouts = try JSONDecoder().decode([Layout].self, from: Data(contentsOf: url))
            try validate(layouts)
            return layouts
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            throw LayoutError.read
        }
    }

    func save(_ layouts: [Layout], replacing previous: [Layout]) throws {
        try validate(layouts)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // Atomic replacement changes the data inode. Lock a stable sibling instead.
            let lock = url.appendingPathExtension("lock")
            let fd = open(lock.path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
            guard fd >= 0 else {
                throw errno == EWOULDBLOCK ? LayoutError.conflict : LayoutError.write
            }
            defer { close(fd) }
            guard try load() == previous else { throw LayoutError.conflict }
            try JSONEncoder().encode(layouts).write(to: url, options: .atomic)
        } catch let error as LayoutError {
            throw error
        } catch {
            throw LayoutError.write
        }
    }
}
