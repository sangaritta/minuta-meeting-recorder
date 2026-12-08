import Foundation
import SQLite3

struct Recording: Identifiable, Hashable {
    var id: Int64
    var title: String
    var createdAt: Date
    var source: String          // virtual | in_person | import
    var duration: Double
    var audioPath: String
    var micPath: String?
    var audioOffset: Double
    var micOffset: Double
    var status: String          // transcribing | done | error
    var language: String?
    var error: String?
}

struct Segment: Identifiable, Hashable {
    var id: Int64 = 0
    var start: Double
    var end: Double
    var speaker: String
    var text: String
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class Database {
    static let shared = Database()
    private var db: OpaquePointer?
    private let lock = NSLock()

    private init() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        sqlite3_open(Paths.dbURL.path, &db)
        _ = run("PRAGMA journal_mode=WAL")
        _ = run("PRAGMA foreign_keys=ON")
        _ = run("""
        CREATE TABLE IF NOT EXISTS recordings(
          id INTEGER PRIMARY KEY, title TEXT, created_at REAL, source TEXT, duration REAL,
          audio_path TEXT, mic_path TEXT, audio_offset REAL DEFAULT 0, mic_offset REAL DEFAULT 0,
          status TEXT, language TEXT, error TEXT)
        """)
        _ = run("""
        CREATE TABLE IF NOT EXISTS segments(
          id INTEGER PRIMARY KEY, recording_id INTEGER REFERENCES recordings(id) ON DELETE CASCADE,
          start REAL, end REAL, speaker TEXT, text TEXT)
        """)
        _ = run("CREATE INDEX IF NOT EXISTS seg_rec ON segments(recording_id)")
    }

    @discardableResult
    private func run(_ sql: String, _ binds: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return 0 }
        defer { sqlite3_finalize(st) }
        for (i, b) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch b {
            case let v as Int64: sqlite3_bind_int64(st, idx, v)
            case let v as Int: sqlite3_bind_int64(st, idx, Int64(v))
            case let v as Double: sqlite3_bind_double(st, idx, v)
            case let v as String: sqlite3_bind_text(st, idx, v, -1, SQLITE_TRANSIENT)
            default: sqlite3_bind_null(st, idx)
            }
        }
        while sqlite3_step(st) == SQLITE_ROW { row?(st) }
        return sqlite3_last_insert_rowid(db)
    }

    private func str(_ st: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_text(st, i).map { String(cString: $0) }
    }

    private static let cols = "id,title,created_at,source,duration,audio_path,mic_path,audio_offset,mic_offset,status,language,error"

    private func recording(_ st: OpaquePointer) -> Recording {
        Recording(
            id: sqlite3_column_int64(st, 0), title: str(st, 1) ?? "",
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(st, 2)),
            source: str(st, 3) ?? "", duration: sqlite3_column_double(st, 4),
            audioPath: str(st, 5) ?? "", micPath: str(st, 6),
            audioOffset: sqlite3_column_double(st, 7), micOffset: sqlite3_column_double(st, 8),
            status: str(st, 9) ?? "", language: str(st, 10), error: str(st, 11))
    }

    func insert(title: String, source: String, duration: Double, audioPath: String, micPath: String?,
                audioOffset: Double, micOffset: Double, status: String) -> Int64 {
        run("""
        INSERT INTO recordings(title,created_at,source,duration,audio_path,mic_path,audio_offset,mic_offset,status)
        VALUES(?,?,?,?,?,?,?,?,?)
        """, [title, Date().timeIntervalSince1970, source, duration, audioPath, micPath, audioOffset, micOffset, status])
    }

    func update(id: Int64, status: String, language: String? = nil, error: String? = nil) {
        run("UPDATE recordings SET status=?, language=COALESCE(?,language), error=? WHERE id=?",
            [status, language, error, id])
    }

    func finish(id: Int64, duration: Double, audioOffset: Double, micOffset: Double) {
        run("UPDATE recordings SET duration=?, audio_offset=?, mic_offset=?, status='transcribing', error=NULL WHERE id=?",
            [duration, audioOffset, micOffset, id])
    }

    func rename(id: Int64, title: String) { run("UPDATE recordings SET title=? WHERE id=?", [title, id]) }

    func replaceSegments(recordingId: Int64, _ segs: [Segment]) {
        run("BEGIN")
        run("DELETE FROM segments WHERE recording_id=?", [recordingId])
        for s in segs {
            run("INSERT INTO segments(recording_id,start,end,speaker,text) VALUES(?,?,?,?,?)",
                [recordingId, s.start, s.end, s.speaker, s.text])
        }
        run("COMMIT")
    }

    func recordings(search: String = "") -> [Recording] {
        var out: [Recording] = []
        if search.isEmpty {
            run("SELECT \(Self.cols) FROM recordings ORDER BY created_at DESC") { out.append(self.recording($0)) }
        } else {
            let like = "%\(search)%"
            run("""
            SELECT \(Self.cols) FROM recordings WHERE title LIKE ?
              OR id IN (SELECT recording_id FROM segments WHERE text LIKE ?)
            ORDER BY created_at DESC
            """, [like, like]) { out.append(self.recording($0)) }
        }
        return out
    }

    func recording(id: Int64) -> Recording? {
        var out: Recording?
        run("SELECT \(Self.cols) FROM recordings WHERE id=?", [id]) { out = self.recording($0) }
        return out
    }

    func segments(recordingId: Int64) -> [Segment] {
        var out: [Segment] = []
        run("SELECT id,start,end,speaker,text FROM segments WHERE recording_id=? ORDER BY start", [recordingId]) {
            out.append(Segment(id: sqlite3_column_int64($0, 0), start: sqlite3_column_double($0, 1),
                               end: sqlite3_column_double($0, 2), speaker: self.str($0, 3) ?? "",
                               text: self.str($0, 4) ?? ""))
        }
        return out
    }

    func delete(id: Int64) { run("DELETE FROM recordings WHERE id=?", [id]) }

    /// Lo que quedo "transcribing" cuando la app se cerro no va a terminar solo.
    func markInterrupted() {
        run("UPDATE recordings SET status='error', error='Interrumpido' WHERE status='transcribing'")
    }
}
