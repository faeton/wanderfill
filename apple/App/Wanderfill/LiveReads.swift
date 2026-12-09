// `AccountReads` over the Swift core's `LiveReadClient` (swift/Sources/WanderRead). The only
// file of the app that imports it, so the core's `Account` does not meet the app's.
//
// `whoami` is `user/status-quick` for the id, as the CLI asks it, then
// `profile/get-profile-data` for the name the profile page shows (`user_data.first_name`
// and `last_name`). The name is for the owner to recognise; the id is what plans are
// bound to.
import Foundation
import WanderModel
import WanderRead

struct LiveReads: AccountReads {
    var isFake: Bool { false }

    func whoami(_ token: Token) async throws(ReadFailure) -> AppAccount {
        do {
            let client = try LiveReadClient(token: token.reveal())
            let account = try await client.whoami()
            let profile = try await client.profile(account.id)
            return AppAccount(id: account.id.raw, name: Self.name(profile.raw))
        } catch {
            throw Self.failure(error)
        }
    }

    /// Visited regions and the catalogue must both arrive, or nothing is shown.
    func regionMarks(_ token: Token) async throws(ReadFailure) -> RegionMarks {
        do {
            let client = try LiveReadClient(token: token.reveal())
            async let visited = client.visitedRegionIDs()
            async let catalogue = client.regionCatalogue()
            let (v, c) = try await (visited, catalogue)
            var names: [Int: String] = [:]
            for (id, region) in c.regions { if let n = region.name { names[id.raw] = n } }
            return RegionMarks(visited: Set(v.map(\.raw)), names: names)
        } catch let error as ReadError {
            throw Self.failure(error)
        } catch {
            throw .failed
        }
    }

    /// `series/get-series-with-group`, every series in one answer: which lists to read again.
    func seriesTickCounts(_ token: Token) async throws(ReadFailure) -> [Int: Int]? {
        do {
            let client = try LiveReadClient(token: token.reveal())
            let counts = try await client.seriesTickCounts()
            return Dictionary(counts.rows.map { ($0.id.raw, $0.ticked) },
                              uniquingKeysWith: { a, _ in a })
        } catch {
            throw Self.failure(error)
        }
    }

    func listedSeries(_ token: Token) async -> Set<Int> {
        guard let client = try? LiveReadClient(token: token.reveal()),
              let index = try? await client.seriesIndex() else { return [] }
        return Set(Self.seriesIDs(index.raw))
    }

    /// Each series is read on its own, four at a time, as the CLI reads; one that fails is in
    /// `notRead`. `only` narrows it to some series; nil reads every one in `series/get-list`.
    func seriesTicks(_ token: Token, only: Set<Int>?) async throws(ReadFailure) -> SeriesTicks {
        let client: LiveReadClient
        let index: SeriesIndex
        do {
            client = try LiveReadClient(token: token.reveal())
            index = try await client.seriesIndex()
        } catch {
            throw Self.failure(error)
        }
        let all = Self.seriesIDs(index.raw)
        guard !all.isEmpty else { throw .failed }
        let ids = only.map { o in all.filter(o.contains) + o.subtracting(all).sorted() } ?? all
        var bySeries: [Int: Set<Int>] = [:]
        var notRead = Set<Int>()
        // Each list's catalogue text goes to the device's cache as it arrives (ObjectTexts).
        await withTaskGroup(of: (Int, Set<Int>?).self) { group in
            var next = ids.makeIterator()
            func add() -> Bool {
                guard let id = next.next() else { return false }
                group.addTask {
                    do {
                        let series = try await client.series(SeriesID(raw: id))
                        var texts: [Int: ObjectText] = [:]
                        for item in series.items {
                            let d = ObjectTexts.plain(item.description, name: item.name)
                            if d != nil || item.link != nil {
                                texts[item.id] = ObjectText(description: d, link: item.link)
                            }
                        }
                        ObjectTexts.save(id, texts)
                        return (id, series.ticked)
                    } catch { return (id, nil) }
                }
                return true
            }
            for _ in 0..<4 { _ = add() }
            while let (id, items) = await group.next() {
                if let items { bySeries[id] = items } else { notRead.insert(id) }
                _ = add()
            }
        }
        return SeriesTicks(bySeries: bySeries, notRead: notRead)
    }

    /// The ids in `series/get-list`'s `data` rows (keys recorded in docs/nomadmania-api.md).
    static func seriesIDs(_ raw: JSONValue) -> [Int] {
        let rows: [JSONValue]
        switch raw {
        case .object(let o): guard case .array(let r)? = o["data"] else { return [] }; rows = r
        case .array(let r): rows = r
        default: return []
        }
        return rows.compactMap { row in
            guard case .object(let r) = row, case .int(let id)? = r["id"] else { return nil }
            return id
        }
    }

    static func failure(_ error: ReadError) -> ReadFailure {
        switch error.kind {
        case .auth: .refused
        case .transport: .offline
        default: .failed
        }
    }

    /// "First Last" from `user_data`, or "" when the answer has neither.
    static func name(_ data: JSONObject) -> String {
        guard case .object(let user)? = data["user_data"] else { return "" }
        let parts = ["first_name", "last_name"].compactMap { key -> String? in
            guard case .string(let s)? = user[key], let text = s.string else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        return parts.joined(separator: " ")
    }
}
