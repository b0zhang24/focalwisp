import Foundation

struct CompletionTracker: Codable, Equatable {
  private(set) var pending: [String: Session] = [:]
  private var viewedAt: [String: Double] = [:]

  var count: Int { pending.count }

  mutating func observe(_ sessions: [Session]) {
    for session in sessions {
      switch session.state {
      case .done:
        if let previous = pending[session.id], previous.since > session.since { continue }
        if let viewed = viewedAt[session.id], viewed >= session.since {
          pending.removeValue(forKey: session.id)
        } else {
          pending[session.id] = session
        }
      case .running, .approval, .input:
        pending.removeValue(forKey: session.id)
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
