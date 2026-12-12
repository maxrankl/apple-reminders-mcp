import Foundation
import Testing

@testable import RemindersCore

@Suite("Per-list access in the app settings")
struct ListAccessTests {
    let all = ["A", "B", "C", "D"]

    @Test func accessIsDerivedFromTheStoredSets() {
        let settings = AppSettings(
            restrictLists: true, allowedListIDs: ["A", "B"], readOnly: false, allowDelete: false,
            readOnlyListIDs: ["B"])
        #expect(settings.access(for: "A") == .readWrite)
        #expect(settings.access(for: "B") == .read)
        #expect(settings.access(for: "C") == .hidden)

        var open = settings
        open.restrictLists = false
        #expect(open.access(for: "C") == .readWrite, "without the restriction every list is visible")
    }

    @Test func settingSeveralListsAtOnce() {
        var settings = AppSettings.initial
        settings.setAccess(.read, for: ["A", "B", "C"], allListIDs: all)
        #expect(all.map { settings.access(for: $0) } == [.read, .read, .read, .hidden])

        settings.setAccess(.readWrite, for: ["B", "C"], allListIDs: all)
        #expect(all.map { settings.access(for: $0) } == [.read, .readWrite, .readWrite, .hidden])

        settings.setAccess(.hidden, for: ["A", "C"], allListIDs: all)
        #expect(all.map { settings.access(for: $0) } == [.hidden, .readWrite, .hidden, .hidden])
        #expect(settings.readOnlyListIDs.isEmpty, "hidden lists leave no stale read-only entry")
        #expect(settings.allowedListIDs == ["B"])
    }

    @Test func hidingWithoutRestrictionKeepsTheOtherListsVisible() {
        var settings = AppSettings(
            restrictLists: false, allowedListIDs: [], readOnly: false, allowDelete: false, readOnlyListIDs: ["D"])
        settings.setAccess(.hidden, for: ["B"], allListIDs: all)
        #expect(settings.restrictLists)
        #expect(all.map { settings.access(for: $0) } == [.readWrite, .hidden, .readWrite, .read])
    }

    @Test func emptySelectionChangesNothing() {
        var settings = AppSettings(restrictLists: false, allowedListIDs: [], readOnly: false, allowDelete: false)
        settings.setAccess(.hidden, for: [], allListIDs: all)
        #expect(!settings.restrictLists)
    }

    @Test func theConfigEnforcesWhatTheAppShows() {
        var settings = AppSettings.initial
        settings.setAccess(.read, for: ["A"], allListIDs: all)
        settings.setAccess(.readWrite, for: ["B"], allListIDs: all)
        let policy = AccessPolicy(config: ServerConfig.effective(environment: EnvironmentConfig(), app: settings))
        let list = { (id: String) in
            ListRecord(id: id, title: id, sourceTitle: "iCloud", sourceType: "caldav", allowsModifications: true)
        }
        #expect(policy.isAllowed(list("A")) && policy.isReadOnly(list("A")))
        #expect(policy.isAllowed(list("B")) && !policy.isReadOnly(list("B")))
        #expect(!policy.isAllowed(list("C")))
    }
}
