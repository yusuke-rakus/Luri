import Foundation
import SQLite3

package struct DevelopmentFollowUp: Codable, Equatable, Sendable {
    package struct Choice: Codable, Equatable, Sendable {
        package let title: String
        package let reference: UUID?
        package let url: URL?

        package init(title: String, reference: UUID? = nil, url: URL? = nil) {
            self.title = title
            self.reference = reference
            self.url = url
        }
    }

    package let goal: String
    package let reference: UUID?
    package let question: String
    package let choices: [Choice]

    package init(goal: String, reference: UUID?, question: String, choices: [Choice]) {
        self.goal = goal
        self.reference = reference
        self.question = question
        self.choices = choices
    }
}

package struct DevelopmentResult: Codable, Equatable, Sendable {
    package enum State: String, Codable, Sendable {
        case applied = "現像を適用しました"
        case held = "適用保留"
        case unchanged = "変更なし"
        case awaitingAnswer = "回答待ち"
    }

    package let state: State
    package let reference: UUID?

    package init(_ state: State, reference: UUID?) {
        self.state = state
        self.reference = reference
    }
}

package struct ChatMessage: Codable, Identifiable, Equatable, Sendable {
    package enum Role: String, Codable, Sendable { case user, assistant, notice }
    package let id: UUID
    package let role: Role
    package let text: String
    package let layer: UUID?
    package let date: Date
    package let reference: ReferenceImage?
    package let followUp: DevelopmentFollowUp?
    package let result: DevelopmentResult?

    package init(_ text: String, role: Role, layer: UUID? = nil, reference: ReferenceImage? = nil,
                 followUp: DevelopmentFollowUp? = nil, result: DevelopmentResult? = nil) {
        id = UUID()
        date = Date()
        self.text = text
        self.role = role
        self.layer = layer
        self.reference = reference
        self.followUp = followUp
        self.result = result
    }
}

package struct ConversationHistory: Sendable {
    private let repository: LibraryRepository
    private let key: String

    package init(repository: LibraryRepository, photo: Photo) throws {
        let original = try Original(photo)
        self.repository = repository
        key = "\(original.id):\(original.size):\(original.modified.timeIntervalSinceReferenceDate.bitPattern)"
    }

    private func query<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        try repository.withDatabase { db in
            try repository.execute(db, """
                CREATE TABLE IF NOT EXISTS chat_messages (
                    sequence INTEGER PRIMARY KEY, photo TEXT NOT NULL, message TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS chat_photo ON chat_messages(photo, sequence);
                """)
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try bind(key, to: statement, at: 1)
            return try body(statement)
        }
    }

    private func bind(_ value: String, to statement: OpaquePointer, at index: Int32) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(statement, index, value, -1, transient) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    @concurrent
    package static func restore(repository: LibraryRepository, photo: Photo) async throws -> (Self, [ChatMessage]) {
        try Task.checkCancellation()
        let history = try Self(repository: repository, photo: photo)
        return (history, try history.load())
    }

    package func load() throws -> [ChatMessage] {
        try query("SELECT message FROM chat_messages WHERE photo = ? ORDER BY sequence") { statement in
            var result: [ChatMessage] = []
            let decoder = JSONDecoder()
            while true {
                try Task.checkCancellation()
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { return result }
                guard step == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
                result.append(try decoder.decode(ChatMessage.self, from: data))
            }
        }
    }

    package func append(_ message: ChatMessage) throws {
        try query("INSERT INTO chat_messages(photo, message) VALUES (?, ?)") { statement in
            let json = try JSONEncoder().encode(message)
            try bind(String(decoding: json, as: UTF8.self), to: statement, at: 2)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    package func clear() throws {
        try query("DELETE FROM chat_messages WHERE photo = ?") { statement in
            guard sqlite3_step(statement) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
