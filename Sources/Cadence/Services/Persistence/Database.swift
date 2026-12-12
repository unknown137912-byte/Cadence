import Foundation
import SQLite3

enum DatabaseError: LocalizedError, Equatable, Sendable {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)
    case bindFailed(String)
    case stepFailed(String)
    case migrationFailed(version: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let message): "Could not open the database: \(message)"
        case .executeFailed(let message): "Database error: \(message)"
        case .prepareFailed(let message): "Database error: \(message)"
        case .bindFailed(let message): "Database error: \(message)"
        case .stepFailed(let message): "Database error: \(message)"
        case .migrationFailed(let version, let message):
            "Database migration to version \(version) failed: \(message)"
        }
    }
}

struct DatabaseMigration: Sendable {
    let version: Int
    let statements: [String]
}

/// Versioned SQLite store. Migrations run forward-only inside a transaction
/// and are recorded in `PRAGMA user_version`, so upgrades are safe and
/// re-running the app never re-applies a migration.
final class Database: @unchecked Sendable {
    static let currentVersion = 3

    static let migrations: [DatabaseMigration] = [
        DatabaseMigration(version: 1, statements: [
            """
            CREATE TABLE IF NOT EXISTS liked_tracks (
                id TEXT PRIMARY KEY,
                item_json TEXT NOT NULL,
                liked_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS history (
                id TEXT PRIMARY KEY,
                item_json TEXT NOT NULL,
                played_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS playlists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS playlist_tracks (
                playlist_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                position INTEGER NOT NULL,
                item_json TEXT NOT NULL,
                PRIMARY KEY (playlist_id, track_id),
                FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS downloads (
                id TEXT PRIMARY KEY,
                item_json TEXT NOT NULL,
                status TEXT NOT NULL,
                progress REAL NOT NULL,
                bytes_received INTEGER NOT NULL,
                total_bytes INTEGER NOT NULL,
                file_path TEXT,
                error TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                retry_count INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS queue_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                queue_json TEXT NOT NULL,
                current_index INTEGER,
                volume REAL NOT NULL,
                repeat_mode TEXT NOT NULL,
                is_shuffled INTEGER NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS idx_playlist_tracks_playlist ON playlist_tracks(playlist_id, position)",
            "CREATE INDEX IF NOT EXISTS idx_history_played ON history(played_at DESC)",
            "CREATE INDEX IF NOT EXISTS idx_liked_liked ON liked_tracks(liked_at DESC)"
        ]),
        DatabaseMigration(version: 2, statements: [
            "ALTER TABLE playlists ADD COLUMN description TEXT",
            "ALTER TABLE playlists ADD COLUMN folder TEXT",
            "ALTER TABLE playlists ADD COLUMN is_smart INTEGER NOT NULL DEFAULT 0",
            """
            CREATE TABLE IF NOT EXISTS followed_artists (
                artist_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                followed_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS track_ratings (
                track_id TEXT PRIMARY KEY,
                stars INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS play_counts (
                track_id TEXT PRIMARY KEY,
                item_json TEXT NOT NULL,
                play_count INTEGER NOT NULL,
                last_played INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS smart_rules (
                playlist_id TEXT PRIMARY KEY,
                rules_json TEXT NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS resume_positions (
                track_id TEXT PRIMARY KEY,
                seconds REAL NOT NULL
            )
            """
        ]),
        DatabaseMigration(version: 3, statements: [
            """
            CREATE TABLE IF NOT EXISTS track_added_dates (
                track_id TEXT PRIMARY KEY,
                added_at INTEGER NOT NULL
            )
            """,
            """
            INSERT OR IGNORE INTO track_added_dates (track_id, added_at)
            SELECT id, liked_at FROM liked_tracks
            """,
            """
            INSERT OR IGNORE INTO track_added_dates (track_id, added_at)
            SELECT id, played_at FROM history
            """,
            """
            INSERT OR IGNORE INTO track_added_dates (track_id, added_at)
            SELECT pt.track_id, p.created_at FROM playlist_tracks pt
            JOIN playlists p ON p.id = pt.playlist_id
            """
        ])
    ]

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.cadence.database")

    init(path: String) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open(path, &handle)
        guard result == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close(handle) }
            throw DatabaseError.openFailed(message)
        }
        db = handle
        try execute("PRAGMA foreign_keys = ON")
        try migrate()
    }

    convenience init(inMemory: Bool = false) throws {
        if inMemory {
            try self.init(path: ":memory:")
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            let directory = base.appendingPathComponent("Cadence", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try self.init(path: directory.appendingPathComponent("cadence.sqlite").path)
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    var userVersion: Int {
        queue.sync {
            guard let db else { return 0 }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK,
                  let statement else { return 0 }
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int(statement, 0))
        }
    }

    private func migrate() throws {
        let current = userVersion
        for migration in Self.migrations where migration.version > current {
            do {
                try execute("BEGIN IMMEDIATE")
                for statement in migration.statements {
                    try execute(statement)
                }
                try execute("PRAGMA user_version = \(migration.version)")
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw DatabaseError.migrationFailed(
                    version: migration.version,
                    message: error.localizedDescription
                )
            }
        }
    }

    // MARK: - Execution

    func execute(_ sql: String) throws {
        try queue.sync {
            guard let db else { throw DatabaseError.executeFailed("database is closed") }
            var errorMessage: UnsafeMutablePointer<CChar>?
            let result = sqlite3_exec(db, sql, nil, nil, &errorMessage)
            if result != SQLITE_OK {
                let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
                if let errorMessage { sqlite3_free(errorMessage) }
                throw DatabaseError.executeFailed(message)
            }
        }
    }

    /// Runs `body` inside a transaction. Rolls back on throw.
    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: - Queries

    func query(_ sql: String, bindings: [DatabaseValue] = []) throws -> [[String: DatabaseValue]] {
        try queue.sync {
            guard let db else { throw DatabaseError.prepareFailed("database is closed") }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(statement) }
            for (index, binding) in bindings.enumerated() {
                try bind(binding, to: statement, at: Int32(index + 1))
            }
            var rows: [[String: DatabaseValue]] = []
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_ROW {
                    rows.append(readRow(statement))
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw DatabaseError.stepFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
            return rows
        }
    }

    func execute(_ sql: String, bindings: [DatabaseValue] = []) throws {
        try queue.sync {
            guard let db else { throw DatabaseError.prepareFailed("database is closed") }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw DatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(statement) }
            for (index, binding) in bindings.enumerated() {
                try bind(binding, to: statement, at: Int32(index + 1))
            }
            let step = sqlite3_step(statement)
            guard step == SQLITE_DONE || step == SQLITE_ROW else {
                throw DatabaseError.stepFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private func bind(_ value: DatabaseValue, to statement: OpaquePointer, at index: Int32) throws {
        guard let db else { throw DatabaseError.bindFailed("database is closed") }
        let result: Int32
        switch value {
        case .text(let text):
            result = sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        case .int(let int):
            result = sqlite3_bind_int64(statement, index, Int64(int))
        case .double(let double):
            result = sqlite3_bind_double(statement, index, double)
        case .null:
            result = sqlite3_bind_null(statement, index)
        }
        guard result == SQLITE_OK else {
            throw DatabaseError.bindFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func readRow(_ statement: OpaquePointer) -> [String: DatabaseValue] {
        let count = sqlite3_column_count(statement)
        var row: [String: DatabaseValue] = [:]
        for index in 0..<count {
            let name = String(cString: sqlite3_column_name(statement, index))
            switch sqlite3_column_type(statement, index) {
            case SQLITE_INTEGER:
                row[name] = .int(Int(sqlite3_column_int64(statement, index)))
            case SQLITE_FLOAT:
                row[name] = .double(sqlite3_column_double(statement, index))
            case SQLITE_NULL:
                row[name] = .null
            default:
                if let text = sqlite3_column_text(statement, index) {
                    row[name] = .text(String(cString: text))
                } else {
                    row[name] = .null
                }
            }
        }
        return row
    }
}

enum DatabaseValue: Equatable, Sendable {
    case text(String)
    case int(Int)
    case double(Double)
    case null

    var stringValue: String? {
        if case .text(let text) = self { return text }
        return nil
    }

    var intValue: Int? {
        if case .int(let int) = self { return int }
        return nil
    }

    var doubleValue: Double? {
        if case .double(let double) = self { return double }
        return nil
    }
}
