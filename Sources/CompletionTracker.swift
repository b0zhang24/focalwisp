import Foundation
import SQLite3

struct CompletionTracker: Codable, Equatable {
  private(set) var pending: [String: Session] = [:]
  private var viewedAt: [String: Double] = [:]

  var count: Int { pending.count }

  mutating func observe(_ sessions: [Session], excluding excluded: Set<String> = []) {
    for id in excluded {
      pending.removeValue(forKey: id)
      viewedAt.removeValue(forKey: id)
    }
    for session in sessions where !excluded.contains(session.id) {
      switch session.state {
      case .done:
        if let previous = pending[session.id], previous.since > session.since { continue }
        if let viewed = viewedAt[session.id], viewed >= session.since {
          pending.removeValue(forKey: session.id)
        } else {
          pending[session.id] = session
        }
      case .running, .approval, .input:
        if let old = pending[session.id], max(session.updated, session.since) >= old.since {
          markViewed(old)
        }
      case .unknown:
        break
      }
    }
  }

  mutating func markViewed(_ session: Session) {
    guard session.state == .done else { return }
    viewedAt[session.id] = max(viewedAt[session.id] ?? session.since, session.since)
    if let current = pending[session.id], current.since <= session.since {
      pending.removeValue(forKey: session.id)
    }
  }

  func isPending(_ session: Session) -> Bool {
    pending[session.id]?.since == session.since
  }

  mutating func releaseArchived(_ sessions: [Session]) {
    guard !sessions.isEmpty else { return }
    for s in sessions where isPending(s) { pending.removeValue(forKey: s.id) }
    if pending.count < pending.capacity / 4 {
      pending = Dictionary(uniqueKeysWithValues: pending.map { ($0.key, $0.value) })
    }
  }

  func expiredReceipts(through cutoff: Double) -> [String: Double] { viewedAt.filter { $0.value <= cutoff } }
  func wasViewed(_ s: Session) -> Bool { viewedAt[s.id].map { $0 >= s.since } ?? false }

  mutating func pruneViewed(through cutoff: Double) {
    if viewedAt.values.contains(where: { $0 <= cutoff }) {
      viewedAt = viewedAt.filter { $0.value > cutoff }
    }
  }

  func includingPending(in sessions: [Session]) -> [Session] {
    var byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    for (id, session) in pending { byID[id] = session }
    return byID.values.sorted {
      if $0.state.waiting != $1.state.waiting { return $0.state.waiting }
      if $0.updated != $1.updated { return $0.updated > $1.updated }
      return $0.id < $1.id
    }
  }
}

final class UnreadArchive {
  struct Scope: Equatable {
    var agent: String? = nil
    var search = ""
  }

  static let pageSize = 20
  private let url: URL?
  private var db: OpaquePointer?

  init(url: URL?) { self.url = url }
  deinit { sqlite3_close(db) }

  private func error() -> NSError {
    NSError(domain: "FocalWisp.UnreadArchive", code: Int(sqlite3_errcode(db)),
            userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
  }

  private func open() throws {
    guard db == nil else { return }
    if let url {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
    }
    do {
      guard sqlite3_open(url?.path ?? ":memory:", &db) == SQLITE_OK else { throw error() }
      sqlite3_busy_timeout(db, 1000)
      let sql = """
        PRAGMA cache_size=-256;
        CREATE TABLE IF NOT EXISTS unread (id TEXT PRIMARY KEY, since REAL NOT NULL, agent TEXT NOT NULL,
                                           searchable TEXT NOT NULL, session BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS receipt (id TEXT PRIMARY KEY, since REAL NOT NULL);
        CREATE INDEX IF NOT EXISTS unread_time ON unread(since DESC,id);
        CREATE INDEX IF NOT EXISTS unread_agent_time ON unread(agent,since DESC,id);
        """
      guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    } catch {
      sqlite3_close(db)
      db = nil
      throw error
    }
  }

  private func query(_ sql: String, _ args: [String] = [], row: ((OpaquePointer) throws -> Void)? = nil) throws {
    try open()
    var ptr: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let stmt = ptr else { throw error() }
    defer { sqlite3_finalize(stmt) }
    for (i, arg) in args.enumerated() {
      guard sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
      else { throw error() }
    }
    var status = sqlite3_step(stmt)
    while status == SQLITE_ROW {
      try row?(stmt)
      status = sqlite3_step(stmt)
    }
    guard status == SQLITE_DONE else { throw error() }
  }

  private func predicate(_ scope: Scope) -> (String, [String]) {
    var terms: [String] = [], args: [String] = []
    if let agent = scope.agent { terms.append("agent=?"); args.append(agent) }
    if !scope.search.isEmpty {
      terms.append("instr(searchable,?)>0")
      args.append(scope.search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
    }
    return (terms.isEmpty ? "" : " WHERE " + terms.joined(separator: " AND "), args)
  }

  func count(_ scope: Scope = Scope()) throws -> Int {
    let (clause, args) = predicate(scope)
    var count = 0
    try query("SELECT count(*) FROM unread" + clause, args) { count = Int(sqlite3_column_int64($0, 0)) }
    return count
  }

  func groups() throws -> [String] {
    var groups: [String] = []
    try query("SELECT DISTINCT agent FROM unread") { groups.append(String(cString: sqlite3_column_text($0, 0))) }
    return groups
  }

  private func session(_ stmt: OpaquePointer) throws -> Session {
    let data = Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
    return try JSONDecoder().decode(Session.self, from: data)
  }

  func page(_ offset: Int, scope: Scope) throws -> [Session] {
    let (clause, args) = predicate(scope)
    var page: [Session] = []
    try query("SELECT session FROM unread" + clause + " ORDER BY since DESC,id LIMIT ? OFFSET ?",
              args + [String(Self.pageSize), String(max(0, offset))]) { page.append(try self.session($0)) }
    return page
  }

  func find(_ id: String) throws -> Session? {
    var result: Session?
    try query("SELECT session FROM unread WHERE id=?", [id]) { result = try self.session($0) }
    return result
  }

  func pendingSince(_ id: String) throws -> Double? {
    var since: Double?
    try query("SELECT since FROM unread WHERE id=?", [id]) { since = sqlite3_column_double($0, 0) }
    return since
  }

  func recordedThrough(_ id: String) throws -> Double {
    var since = -Double.infinity
    try query("SELECT since FROM receipt WHERE id=? UNION ALL SELECT since FROM unread WHERE id=?", [id, id]) {
      since = max(since, sqlite3_column_double($0, 0))
    }
    return since
  }

  func clear(_ scope: Scope) throws {
    let (clause, args) = predicate(scope)
    try transaction {
      try query("INSERT INTO receipt SELECT id,since FROM unread " + (clause.isEmpty ? "WHERE 1" : clause)
                + " ON CONFLICT(id) DO UPDATE SET since=max(receipt.since,excluded.since)", args)
      try query("DELETE FROM unread" + clause, args)
    }
  }

  private func transaction(_ body: () throws -> Void) throws {
    try query("BEGIN IMMEDIATE")
    do {
      try body()
      try query("COMMIT")
    } catch {
      try? query("ROLLBACK")
      throw error
    }
  }

  func reconcile(older: [Session], removeThrough: [String: Double], excluded: Set<String>,
                 receipts: [String: Double] = [:]) throws {
    guard !older.isEmpty || !removeThrough.isEmpty || !excluded.isEmpty || !receipts.isEmpty else { return }
    try transaction {
      for (id, stamp) in receipts {
        try query("INSERT INTO receipt VALUES(?,?) ON CONFLICT(id) DO UPDATE SET since=max(receipt.since,excluded.since)",
                  [id, String(stamp)])
        try query("DELETE FROM unread WHERE id=? AND since<=?", [id, String(stamp)])
      }
      for s in older {
        let data = try JSONEncoder().encode(s)
        let searchable = [s.localizedTitle, s.agent, s.target.host, s.project, s.localizedDetail]
          .joined(separator: "\n").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        try query("""
          INSERT INTO unread SELECT ?,?,?,?,? WHERE NOT EXISTS(SELECT 1 FROM receipt WHERE id=? AND since>=?)
          ON CONFLICT(id) DO UPDATE SET since=excluded.since,
          agent=excluded.agent,searchable=excluded.searchable,session=excluded.session WHERE excluded.since>=unread.since
          """, [s.id, String(s.since), s.agentGroup, searchable, String(decoding: data, as: UTF8.self), s.id, String(s.since)])
      }
      for (id, stamp) in removeThrough {
        let args = [id, String(stamp)]
        try query("""
          INSERT INTO receipt SELECT id,since FROM unread WHERE id=? AND since<=?
          ON CONFLICT(id) DO UPDATE SET since=max(receipt.since,excluded.since)
          """, args)
        try query("DELETE FROM unread WHERE id=? AND since<=?", args)
      }
      for id in excluded {
        try query("DELETE FROM unread WHERE id=?", [id])
      }
    }
  }
}
