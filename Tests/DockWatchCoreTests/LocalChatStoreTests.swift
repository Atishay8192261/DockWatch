import DockWatchCore
import Foundation
import SQLite3
import Testing

@Suite("LocalChatStore Tests")
struct LocalChatStoreTests {
    @Test("Reads Ollama-schema SQLite chats cleanly in read-only mode")
    func readsOllamaSchemaChats() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockWatchChatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("db.sqlite")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let setupSQL = """
            CREATE TABLE chats (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL DEFAULT '',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                browser_state TEXT
            );
            CREATE TABLE messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                chat_id TEXT NOT NULL,
                role TEXT NOT NULL,
                content TEXT NOT NULL DEFAULT '',
                model_name TEXT,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            INSERT INTO chats (id, title, created_at) VALUES ('c1', 'Explain Rust vs Swift', '2026-12-26 18:00:00');
            INSERT INTO messages (chat_id, role, content, model_name, updated_at)
                VALUES ('c1', 'user', 'Why is Swift lighter on macOS?', 'gpt-oss:20b', '2026-12-26 18:01:00');
            INSERT INTO messages (chat_id, role, content, model_name, updated_at)
                VALUES ('c1', 'assistant', 'Native Swift uses ARC and AppKit without a WebView.', 'gpt-oss:20b', '2026-12-26 18:01:10');
        """
        #expect(sqlite3_exec(db, setupSQL, nil, nil, nil) == SQLITE_OK)

        let reader = LocalChatStore(databaseURL: dbURL)
        let chats = reader.readRecentOllamaChats(limit: 10)
        #expect(chats.count == 1)
        #expect(chats[0].title == "Explain Rust vs Swift")
        #expect(chats[0].modelName == "gpt-oss:20b")
        #expect(chats[0].messageCount == 2)
        #expect(chats[0].lastPreview.contains("Native Swift"))
    }
}
