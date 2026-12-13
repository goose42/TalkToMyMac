import Foundation
import SQLite3
import TalkToMyMacCore

/// One comparison of two models over a fixed list of recordings.
struct ComparisonRun: Identifiable, Hashable {
    let id: String
    let createdAt: Date
    let modelA: String
    let modelB: String
    let percentage: Int
    /// Picked the recordings, and shuffles the models while judging blind.
    let seed: UInt64
    /// ISO language code both models are given; nil lets them detect it.
    let language: String?

    /// A name for a model, even one this version no longer offers.
    static func name(of modelID: String) -> String { ComparisonModel(id: modelID)?.name ?? modelID }
}

/// A recording in a comparison, with the transcript saved when it was dictated. The transcript
/// is copied here so purging the history doesn't change past comparisons.
struct ComparisonRecording: Identifiable, Hashable {
    let id: String
    let timestamp: Date
    let audioSeconds: Double
    let savedText: String
    let savedModelID: String?
}

/// What a model made of one recording.
struct ComparisonOutput {
    /// Empty if the model heard nothing, or failed.
    let text: String
    let seconds: Double
    let error: String?
}

/// Saves comparisons in a SQLite database of their own, so replayed recordings never mix with
/// the dictation history or its metrics.
@MainActor
final class ComparisonStore {
    static var databaseURL: URL { AudioCapture.dataDirectory.appendingPathComponent("model_comparisons.sqlite") }

    private var db: OpaquePointer?

    init() {
        try? FileManager.default.createDirectory(at: AudioCapture.dataDirectory, withIntermediateDirectories: true)
        guard sqlite3_open(Self.databaseURL.path, &db) == SQLITE_OK else {
            print("[ComparisonStore] Failed to open the database")
            db = nil
            return
        }
        execute("PRAGMA foreign_keys = ON;")
        execute("""
            CREATE TABLE IF NOT EXISTS runs (
                id TEXT PRIMARY KEY, created_at REAL NOT NULL, model_a TEXT NOT NULL, model_b TEXT NOT NULL,
                percentage INTEGER NOT NULL, seed INTEGER NOT NULL, language TEXT
            );
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS recordings (
                run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE, position INTEGER NOT NULL,
                recording_id TEXT NOT NULL, timestamp REAL NOT NULL, audio_seconds REAL NOT NULL,
                saved_text TEXT NOT NULL, saved_model TEXT, PRIMARY KEY (run_id, recording_id)
            );
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS outputs (
                run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE, model_id TEXT NOT NULL,
                recording_id TEXT NOT NULL, text TEXT NOT NULL, seconds REAL NOT NULL, error TEXT,
                PRIMARY KEY (run_id, model_id, recording_id)
            );
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS resources (
                run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE, model_id TEXT NOT NULL,
                usage TEXT NOT NULL,              -- ResourceUsage as JSON
                PRIMARY KEY (run_id, model_id)
            );
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS verdicts (
                run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE, recording_id TEXT NOT NULL,
                verdict TEXT NOT NULL, PRIMARY KEY (run_id, recording_id)
            );
            """)
    }

    isolated deinit { sqlite3_close(db) }

    // MARK: Write

    func insert(_ run: ComparisonRun, recordings: [ComparisonRecording]) -> Bool {
        guard execute("BEGIN;") else { return false }
        let ok = execute("INSERT INTO runs VALUES (?, ?, ?, ?, ?, ?, ?);",
                         [run.id, run.createdAt.timeIntervalSince1970, run.modelA, run.modelB, run.percentage,
                          Int(Int64(bitPattern: run.seed)), run.language])
            && recordings.enumerated().allSatisfy { position, recording in
                execute("INSERT INTO recordings VALUES (?, ?, ?, ?, ?, ?, ?);",
                        [run.id, position, recording.id, recording.timestamp.timeIntervalSince1970,
                         recording.audioSeconds, recording.savedText, recording.savedModelID])
            }
        guard ok, execute("COMMIT;") else {
            execute("ROLLBACK;")
            return false
        }
        return true
    }

    @discardableResult
    func save(_ output: ComparisonOutput, of recordingID: String, model: String, run: String) -> Bool {
        execute("INSERT OR REPLACE INTO outputs VALUES (?, ?, ?, ?, ?, ?);",
                [run, model, recordingID, output.text, output.seconds, output.error])
    }

    func save(_ usage: ResourceUsage, model: String, run: String) {
        guard let json = try? JSONEncoder().encode(usage) else { return }
        execute("INSERT OR REPLACE INTO resources VALUES (?, ?, ?);", [run, model, String(decoding: json, as: UTF8.self)])
    }

    func save(_ verdict: ComparisonVerdict, on recordingID: String, run: String) {
        execute("INSERT OR REPLACE INTO verdicts VALUES (?, ?, ?);", [run, recordingID, verdict.rawValue])
    }

    func delete(_ run: ComparisonRun) { execute("DELETE FROM runs WHERE id = ?;", [run.id]) }

    func deleteAll() {
        execute("DELETE FROM runs;")
        execute("VACUUM;")
    }

    // MARK: Read

    /// Newest first.
    func runs() -> [ComparisonRun] {
        rows("SELECT id, created_at, model_a, model_b, percentage, seed, language FROM runs ORDER BY created_at DESC;") {
            ComparisonRun(id: $0.text(0) ?? "", createdAt: Date(timeIntervalSince1970: $0.real(1)),
                          modelA: $0.text(2) ?? "", modelB: $0.text(3) ?? "", percentage: $0.int(4),
                          seed: UInt64(bitPattern: Int64($0.int(5))), language: $0.text(6))
        }
    }

    func recordings(run: String) -> [ComparisonRecording] {
        rows("""
            SELECT recording_id, timestamp, audio_seconds, saved_text, saved_model
            FROM recordings WHERE run_id = ? ORDER BY position;
            """, [run]) {
            ComparisonRecording(id: $0.text(0) ?? "", timestamp: Date(timeIntervalSince1970: $0.real(1)),
                                audioSeconds: $0.real(2), savedText: $0.text(3) ?? "", savedModelID: $0.text(4))
        }
    }

    /// By recording ID.
    func outputs(run: String, model: String) -> [String: ComparisonOutput] {
        Dictionary(rows("SELECT recording_id, text, seconds, error FROM outputs WHERE run_id = ? AND model_id = ?;",
                        [run, model]) {
            ($0.text(0) ?? "", ComparisonOutput(text: $0.text(1) ?? "", seconds: $0.real(2), error: $0.text(3)))
        }, uniquingKeysWith: { $1 })
    }

    func usage(run: String, model: String) -> ResourceUsage? {
        rows("SELECT usage FROM resources WHERE run_id = ? AND model_id = ?;", [run, model]) { $0.text(0) }
            .first.flatMap { $0 }
            .flatMap { try? JSONDecoder().decode(ResourceUsage.self, from: Data($0.utf8)) }
    }

    /// By recording ID.
    func verdicts(run: String) -> [String: ComparisonVerdict] {
        Dictionary(rows("SELECT recording_id, verdict FROM verdicts WHERE run_id = ?;", [run]) {
            ($0.text(0) ?? "", $0.text(1).flatMap(ComparisonVerdict.init(rawValue:)))
        }, uniquingKeysWith: { $1 }).compactMapValues { $0 }
    }

    static func fileSize() -> Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: databaseURL.path)[.size]) as? NSNumber
        return size?.int64Value ?? 0
    }

    // MARK: Helpers

    private struct Row {
        let statement: OpaquePointer?

        func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
    }

    /// Runs one statement. Parameters may be `String`, `Double`, `Int`, or nil for NULL.
    @discardableResult
    private func execute(_ sql: String, _ parameters: [Any?] = []) -> Bool {
        guard let statement = prepare(sql, parameters) else { return false }
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW { result = sqlite3_step(statement) }
        if result != SQLITE_DONE { logError("Step failed") }
        return result == SQLITE_DONE
    }

    private func rows<T>(_ sql: String, _ parameters: [Any?] = [], _ decode: (Row) -> T) -> [T] {
        guard let statement = prepare(sql, parameters) else { return [] }
        defer { sqlite3_finalize(statement) }
        var results: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW { results.append(decode(Row(statement: statement))) }
        return results
    }

    private func prepare(_ sql: String, _ parameters: [Any?]) -> OpaquePointer? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            logError("Prepare failed")
            return nil
        }
        // Tells SQLite to copy bound strings, which are temporaries here.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, parameter) in zip(Int32(1)..., parameters) {
            switch parameter {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, transient)
            case let real as Double: sqlite3_bind_double(statement, index, real)
            case let int as Int:     sqlite3_bind_int64(statement, index, Int64(int))
            default:                 sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func logError(_ message: String) {
        print("[ComparisonStore] \(message): \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database")")
    }
}
