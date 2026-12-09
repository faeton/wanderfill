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
