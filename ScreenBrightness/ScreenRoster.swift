/// Works out which screens to keep, add and drop when the set of online displays changes.
/// Pure, so the bookkeeping can be tested without real displays.
enum ScreenRoster {
    /// `keep` and `remove` follow the order of `existing`; `add` follows the order of `online`.
    static func reconcile(existing: [UInt32], online: [UInt32]) -> (keep: [UInt32], add: [UInt32], remove: [UInt32]) {
        let onlineSet = Set(online)
        let existingSet = Set(existing)
        var seen = Set<UInt32>()
        let add = online.filter { !existingSet.contains($0) && seen.insert($0).inserted }
        return (keep: existing.filter { onlineSet.contains($0) },
                add: add,
                remove: existing.filter { !onlineSet.contains($0) })
    }
}
