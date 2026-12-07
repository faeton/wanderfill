import Testing
@testable import WanderModel

/// The ethos tests of docs/swift-rebuild.md R7 that apply to what is ported so far. They
/// guard a rule, not a behaviour, and are never loosened: if a change seems to need it,
/// that is the conversation in AGENTS.md rule 2, not a test to update.

/// Deletions are not plan ops (`test_deletions_are_not_plan_ops`): no kind a plan may hold
/// removes anything, and a plan that names one is refused before anything is sent.
@Test func deletionsAreNotPlanOps() throws {
    for kind in Validate.kinds {
        #expect(!kind.contains("delete") && !kind.contains("unmark") && !kind.contains("remove"),
                "\(kind)")
    }
    #expect(Validate.kinds == ["add_visit", "update_visit", "create_trip", "mark_dare",
                               "mark_kye", "mark_tcc", "tick_series"])
    for kind in ["delete_visit", "delete_trip", "unmark_dare", "unmark_kye", "set_not_visited"] {
        let plan = try WirePlan(fields: JSONObject([
            ("account", .int(1)),
            ("ops", .array([.object(JSONObject([("kind", .string(JSONString(kind))),
                                                ("bucket", .string(JSONString("apply"))),
                                                ("region", .int(570))]))])),
        ]))
        #expect(Validate.problems(plan) == ["ops[0] \(kind) '': unknown kind"])
    }
}
