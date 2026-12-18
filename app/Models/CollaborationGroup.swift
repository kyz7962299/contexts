import Foundation

struct CollaborationGroup: Identifiable {
    let latest: ActivityEvent
    private(set) var events: [ActivityEvent]
    var id: String { events.last?.id ?? latest.id }
    var projectTitle: String { events.first { !$0.taskTitle.isEmpty }?.taskTitle ?? "" }
    private struct Key: Hashable {
        let client: String
        let run: String?
        let scope: String
    }

    // Input is newest first. Explicit runs can span many minutes and interleave.
    static func grouped(_ events: [ActivityEvent]) -> [Self] {
        var groups: [Self] = []
        var previous: [Key: Int] = [:]
        var nearest: [Key: Int] = [:]
        for event in events {
            let client = ActivityEvent.clientKey(event.client)
            let key = Key(client: client, run: event.runID, scope: event.scope)
            let source = Key(client: client, run: event.runID, scope: "")
            let unscoped = event.scope.isEmpty || event.scope == "global"
            let attachToNearest = unscoped && (event.command == "ls" || event.runID != nil)
            var candidate = attachToNearest ? nearest[source] : previous[key]
            // A run may finish with a global query, before we encounter its project in reverse order.
            if event.runID != nil, !unscoped, candidate == nil, let index = nearest[source],
               groups[index].events.allSatisfy({ $0.scope.isEmpty || $0.scope == "global" }) {
                candidate = index
                previous[key] = index
            }
            if let index = candidate, let neighbor = groups[index].events.last,
               event.runID != nil || isNearby(event, neighbor) {
                groups[index].events.append(event)
                nearest[source] = index
                continue
            }
            previous[key] = groups.count
            nearest[source] = groups.count
            groups.append(Self(latest: event, events: [event]))
        }
        return groups
    }

    private static func isNearby(_ older: ActivityEvent, _ newer: ActivityEvent) -> Bool {
        guard let first = ContextDateFormatter.parse(older.at),
              let last = ContextDateFormatter.parse(newer.at) else { return false }
        return (0...90).contains(last.timeIntervalSince(first))
    }
}
