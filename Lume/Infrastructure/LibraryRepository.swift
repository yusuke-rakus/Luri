import Foundation
import SQLite3

/// The local SQLite library contains explicit registrations and per-original chat history.
package struct LibraryRepository {
    package struct Entry: Equatable {
        package let url: URL
        package let folder: Bool
        package let expanded: Bool

        package init(url: URL, folder: Bool, expanded: Bool) {
            self.url = url
            self.folder = folder
            self.expanded = expanded
        }
    }

    private let file: URL
    package init(file: URL = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "Lume")
        .appending(path: "Library.sqlite")) {
        self.file = file
    }

    func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open(file.path, &connection) == SQLITE_OK, let db = connection else {
            throw CocoaError(.fileWriteUnknown)
        }
        try execute(db, """
            CREATE TABLE IF NOT EXISTS library_entries (
                position INTEGER PRIMARY KEY,
                path TEXT NOT NULL,
                folder INTEGER NOT NULL CHECK(folder IN (0, 1)),
                expanded INTEGER NOT NULL CHECK(expanded IN (0, 1))
            )
            """)
        return try body(db)
    }

    func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    package func load() throws -> [Entry] {
        try withDatabase { db in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = "SELECT path, folder, expanded FROM library_entries ORDER BY position"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var entries: [Entry] = []
            while true {
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { return entries }
                guard result == SQLITE_ROW, let text = sqlite3_column_text(statement, 0),
                      let path = String(validating: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, 0))), as: UTF8.self), path.hasPrefix("/") else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let folder = sqlite3_column_int(statement, 1) != 0
                entries.append(Entry(url: URL(fileURLWithPath: path, isDirectory: folder),
                                     folder: folder, expanded: sqlite3_column_int(statement, 2) != 0))
            }
        }
    }

    package func save(_ entries: [Entry]) throws {
        try withDatabase { db in
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, "DELETE FROM library_entries")
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                let sql = "INSERT INTO library_entries (path, folder, expanded) VALUES (?, ?, ?)"
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                    throw CocoaError(.fileWriteUnknown)
                }
                for entry in entries {
                    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    guard sqlite3_reset(statement) == SQLITE_OK,
                          sqlite3_bind_text(statement, 1, entry.url.path, -1, transient) == SQLITE_OK,
                          sqlite3_bind_int(statement, 2, entry.folder ? 1 : 0) == SQLITE_OK,
                          sqlite3_bind_int(statement, 3, entry.expanded ? 1 : 0) == SQLITE_OK,
                          sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
                }
                try execute(db, "COMMIT")
            } catch {
                try? execute(db, "ROLLBACK")
                throw error
            }
        }
    }
}
