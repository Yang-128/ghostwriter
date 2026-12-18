import GRDB

extension MemoryStore {
    /// Writing sessions whose text contains each word, compared like the full-text index:
    /// lowercased and without Latin diacritics. Results are cached only until writing changes.
    public func sessionCounts(containing words: [String]) throws -> [String: Int] {
        let keys = Array(Set(words.map(Words.fold))).filter { !$0.isEmpty }
        guard !keys.isEmpty else { return [:] }

        let snapshot = state.withLock { state -> (generation: Int, cached: [String: Int], missing: [String]) in
            var cached: [String: Int] = [:]
            var missing: [String] = []
            for key in keys {
                if let entry = state.sessionCounts[key], entry.generation == state.writingGeneration {
                    cached[key] = entry.count
                } else {
                    missing.append(key)
                }
            }
            return (state.writingGeneration, cached, missing)
        }

        guard !snapshot.missing.isEmpty else { return snapshot.cached }

        let fetched = try writer.read { db -> [String: Int] in
            var counts: [String: Int] = [:]
            for key in snapshot.missing {
                let phrase = "\"" + key.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                counts[key] = try Int.fetchOne(
                    db,
                    sql: "SELECT count(*) FROM writing_sessions_ft WHERE writing_sessions_ft MATCH ?",
                    arguments: ["text : " + phrase]
                ) ?? 0
            }
            return counts
        }

        state.withLock { state in
            guard state.writingGeneration == snapshot.generation else { return }
            if state.sessionCounts.count + fetched.count > 512 {
                state.sessionCounts.removeAll(keepingCapacity: true)
            }
            for (key, count) in fetched.prefix(512) {
                state.sessionCounts[key] = (snapshot.generation, count)
            }
        }
        return snapshot.cached.merging(fetched) { _, new in new }
    }

    /// Writing sessions whose text contains word, compared like the full-text index.
    public func sessionCount(containing word: String) throws -> Int {
        try sessionCounts(containing: [word])[Words.fold(word)] ?? 0
    }
}
