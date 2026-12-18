import GRDB

extension MemoryStore {
    /// Writing sessions whose text contains `word`, compared like the full-text index: lowercased, without Latin diacritics.
    /// Results are cached only until writing changes; the cache is bounded and stores counts, never text.
    public func sessionCount(containing word: String) throws -> Int {
        let key = Words.fold(word)
        let cached = state.withLock { state -> (generation: Int, count: Int?) in
            let entry = state.sessionCounts[key]
            return (state.writingGeneration, entry?.generation == state.writingGeneration ? entry?.count : nil)
        }
        if let count = cached.count { return count }

        let phrase = "\"" + key.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        let count = try writer.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT count(*) FROM writing_sessions_ft WHERE writing_sessions_ft MATCH ?",
                arguments: ["text : " + phrase]
            ) ?? 0
        }
        state.withLock { state in
            guard state.writingGeneration == cached.generation else { return }
            if state.sessionCounts.count >= 512 { state.sessionCounts.removeAll(keepingCapacity: true) }
            state.sessionCounts[key] = (cached.generation, count)
        }
        return count
    }
}
