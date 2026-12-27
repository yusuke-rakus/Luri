import Foundation

package struct FileID: Hashable, Sendable {
    private enum Key: Hashable {
        case file(UInt64, UInt64)
        case path(String)
    }
    private let key: Key

    package init(_ url: URL) {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        if let attrs = try? FileManager.default.attributesOfItem(atPath: canonical.path),
           let volume = attrs[.systemNumber] as? NSNumber, let inode = attrs[.systemFileNumber] as? NSNumber {
            key = .file(volume.uint64Value, inode.uint64Value)
        } else {
            key = .path(canonical.path)
        }
    }
}

package struct Photo: Identifiable, Hashable, Sendable {
    package let id: FileID
    package let url: URL
    package let modified: Date?
    package let size: Int?
    package var name: String { url.lastPathComponent }

    package init(_ url: URL) {
        self.url = url
        id = FileID(url)
        let info = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        modified = info?.contentModificationDate
        size = info?.fileSize
    }
}

package enum GroupID: Hashable, Sendable {
    case folder(FileID)
    case loose
}

package enum TileSize: String, CaseIterable {
    case small, medium, large
}

package struct PhotoGroup: Identifiable, Sendable {
    package let id: GroupID
    package var folder: URL?
    package var photos: [Photo] = []
    package var missing: [URL] = []
    package var scanning = false
    package var message: String?
    package var expanded = true
    package var name: String { folder?.lastPathComponent ?? "個別に開いた写真" }

    package init(folder: URL?) {
        self.folder = folder
        id = folder.map { .folder(FileID($0)) } ?? .loose
    }
}

package struct Request: Equatable, Sendable {
    package let id: FileID
    package let serial: Int
}

package enum GroupInsertion {
    case before, after
}

package struct Library {
    package var groups: [PhotoGroup] = []
    package private(set) var selected: Photo?
    package private(set) var request: Request?
    private var serial = 0
    private var registered: Set<FileID> = []

    package init() {}

    // A tile selection never starts or accepts a full-resolution render.
    package mutating func selectTile(_ photo: Photo?) {
        selected = photo
        request = nil
    }

    @discardableResult
    package mutating func select(_ photo: Photo?) -> Request? {
        serial += 1
        selected = photo
        request = photo.map { Request(id: $0.id, serial: serial) }
        return request
    }

    package mutating func prepare(_ group: PhotoGroup) -> Int {
        if let index = index(of: group.id) {
            groups[index].folder = group.folder
            groups[index].expanded = true
            groups[index].message = nil
            return index
        }
        groups.append(group)
        return groups.count - 1
    }

    package func index(of id: GroupID) -> Int? { groups.firstIndex { $0.id == id } }

    package mutating func append(_ photos: [Photo], to index: Int) {
        for photo in photos where registered.insert(photo.id).inserted {
            groups[index].photos.append(photo)
        }
    }

    // Only prune stale entries after a successful rescan. Cancellation preserves the old list.
    package mutating func finish(_ index: Int, contents: [FileID: Photo]) {
        if groups[index].folder != nil {
            groups[index].photos = groups[index].photos.compactMap { photo in
                guard let updated = contents[photo.id] else {
                    registered.remove(photo.id)
                    return nil
                }
                return updated
            }
        }
        groups[index].photos.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        groups[index].scanning = false
        if let selected, !registered.contains(selected.id) { select(nil) }
    }

    package mutating func remove(_ index: Int) {
        let group = groups.remove(at: index)
        registered.subtract(group.photos.map(\.id))
        if let selected, !registered.contains(selected.id) { select(nil) }
    }

    package mutating func moveGroup(_ id: GroupID, relativeTo target: GroupID, placement: GroupInsertion) -> Bool {
        guard let from = index(of: id), let anchor = index(of: target) else { return false }
        let gap = anchor + (placement == .after ? 1 : 0)
        let destination = from < gap ? gap - 1 : gap
        guard destination != from else { return false }
        moveGroup(id, to: destination)
        return true
    }

    package mutating func moveGroup(_ id: GroupID, to destination: Int) {
        guard let from = index(of: id), groups.indices.contains(destination), from != destination else { return }
        let group = groups.remove(at: from)
        groups.insert(group, at: destination)
    }
}
