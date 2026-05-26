import XCTest
@testable import ClaudeSwitchCore

final class BindingsApplierTests: XCTestCase {
    private func seedTwoProfiles(_ store: ProfileStore) throws -> (Profile, Profile) {
        let a = Profile(id: "A", emailAddress: "a@x.com")
        let b = Profile(id: "B", emailAddress: "b@x.com")
        try store.save(a)
        try store.save(b)
        return (a, b)
    }

    func testNoMatchWhenPathHasNoBinding() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        _ = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        var switcherCalls: [String] = []
        let applier = BindingsApplier(
            bindingsStore: bindings, profileStore: store,
            switcher: { switcherCalls.append($0) },
            isClaudeRunning: { false })

        XCTAssertEqual(try applier.apply(forPath: "/tmp/x"), .noMatch)
        XCTAssertEqual(switcherCalls, [])
    }

    func testAlreadyActiveWhenBindingProfileIsActive() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (a, _) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: a.id))
        try store.setActiveProfileID(a.id)
        var switcherCalls: [String] = []
        let applier = BindingsApplier(
            bindingsStore: bindings, profileStore: store,
            switcher: { switcherCalls.append($0) },
            isClaudeRunning: { false })

        XCTAssertEqual(try applier.apply(forPath: "/x"), .alreadyActive)
        XCTAssertEqual(switcherCalls, [])
    }

    func testMissingProfileWhenBindingPointsAtDeletedProfile() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: "ghost"))
        let applier = BindingsApplier(
            bindingsStore: bindings, profileStore: store,
            switcher: { _ in XCTFail("should not switch") },
            isClaudeRunning: { false })

        XCTAssertEqual(try applier.apply(forPath: "/x"),
                       .missingProfile(profileID: "ghost"))
    }

    func testClaudeRunningWhenBindingMatchesButProcessIsActive() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (_, b) = try seedTwoProfiles(store)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: b.id))
        let applier = BindingsApplier(
            bindingsStore: bindings, profileStore: store,
            switcher: { _ in XCTFail("should not switch while claude running") },
            isClaudeRunning: { true })

        XCTAssertEqual(try applier.apply(forPath: "/x"),
                       .claudeRunningSkipped(profileID: b.id))
    }

    func testSwitchedWhenBindingMatchesDifferentProfile() throws {
        let paths = makeTempHome(self)
        let store = ProfileStore(paths: paths)
        let (a, b) = try seedTwoProfiles(store)
        try store.setActiveProfileID(a.id)
        let bindings = BindingsStore(paths: paths)
        try bindings.add(Binding(prefix: "/x", profileID: b.id))
        var switcherCalls: [String] = []
        let applier = BindingsApplier(
            bindingsStore: bindings, profileStore: store,
            switcher: { switcherCalls.append($0) },
            isClaudeRunning: { false })

        let decision = try applier.apply(forPath: "/x/src")
        XCTAssertEqual(decision, .switched(profileID: b.id,
                                           emailAddress: b.emailAddress))
        XCTAssertEqual(switcherCalls, [b.id])
    }
}
