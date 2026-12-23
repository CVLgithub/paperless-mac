import Foundation
import XCTest
@testable import PaperlessCore

// MARK: - When the server is asked about its tasks (D3)

final class TaskPollPlanTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func counts(running: Int, done: Int, failed: Int = 0) -> PaperlessTaskStatusCounts {
        PaperlessTaskStatusCounts(all: running + done + failed, needsAttention: failed, inProgress: running, completed: done)
    }

    /// Asks as the plan says and tells at which second the documents are loaded again and when it ends.
    private func run(
        _ plan: inout TaskPollPlan, expectsResult: Bool = true, loaded: Int = 0, until limit: TimeInterval = 7200,
        _ answer: (TimeInterval) -> PaperlessTaskStatusCounts
    ) -> (questions: [TimeInterval], reloads: [TimeInterval], end: TimeInterval?) {
        var time = plan.start(expectsResult: expectsResult, now: start)
        var questions: [TimeInterval] = [], reloads: [TimeInterval] = []
        while time < limit {
            questions.append(time)
            let step = plan.answered(answer(time), loaded: loaded, now: start.addingTimeInterval(time))
            if step.reloadsDocuments { reloads.append(time) }
            guard let pause = step.pause else { return (questions, reloads, time) }
            XCTAssertGreaterThan(pause, 0)
            time += pause
        }
        return (questions, reloads, nil)
    }

    func testDocumentsShowAlthoughAnotherTaskHangs() {
        var plan = TaskPollPlan()
        // One task never ends. The own one is through after ten seconds.
        let result = run(&plan) { $0 < 10 ? self.counts(running: 2, done: 7) : self.counts(running: 1, done: 8) }
        XCTAssertEqual(result.reloads.count, 1)
        XCTAssertLessThan(result.reloads[0], 15)
        XCTAssertNotNil(result.end, "Irgendwann fragt niemand mehr.")
        XCTAssertLessThan(result.end ?? 0, 35 * 60)
        XCTAssertFalse(plan.isRunning)
        XCTAssertLessThan(result.questions.count, 60, "Früher waren es 15 je Minute, ohne Ende.")
    }

    func testPausesGrowWhileNothingMovesAndShrinkAgain() {
        var plan = TaskPollPlan()
        var now = start.addingTimeInterval(plan.start(expectsResult: true, now: start))
        var pauses: [TimeInterval] = []
        for _ in 0..<20 {
            guard let pause = plan.answered(counts(running: 1, done: 0), now: now).pause else { break }
            pauses.append(pause)
            now.addTimeInterval(pause)
        }
        XCTAssertEqual(pauses.first, 4)
        XCTAssertEqual(pauses.max(), 60)
        XCTAssertEqual(pauses, pauses.sorted())
        XCTAssertEqual(plan.answered(counts(running: 1, done: 1), now: now).pause, 4)
    }

    func testLargeImportReloadsNowAndThenAndOnceAtTheEnd() {
        func reloads(loaded: Int) -> [TimeInterval] {
            var plan = TaskPollPlan()
            return run(&plan, loaded: loaded) { time in
                let done = min(100, Int(time / 6))
                return self.counts(running: 100 - done, done: done)
            }.reloads
        }
        let few = reloads(loaded: 40)
        XCTAssertLessThanOrEqual(few.count, 42)
        XCTAssertGreaterThan(few.count, 20)
        for (earlier, later) in zip(few, few.dropFirst().dropLast()) { XCTAssertGreaterThanOrEqual(later - earlier, 15) }
        XCTAssertGreaterThanOrEqual(few.last ?? 0, 600, "Das letzte Dokument fehlt nicht.")
        XCTAssertLessThanOrEqual(reloads(loaded: 1000).count, 12, "Viele geladene Dokumente werden seltener geholt.")
    }

    func testQuickTaskThatNobodySawRunningStillShows() {
        var plan = TaskPollPlan()
        let result = run(&plan) { _ in self.counts(running: 0, done: 5) }
        XCTAssertEqual(result.questions, [1, 3, 5, 7])
        XCTAssertEqual(result.reloads, [7])
        XCTAssertEqual(result.end, 7)
    }

    func testNothingIsLoadedIfNothingWasFinished() {
        var plan = TaskPollPlan()
        XCTAssertEqual(run(&plan, expectsResult: false) { _ in self.counts(running: 0, done: 5) }.reloads, [])
        XCTAssertEqual(run(&plan, expectsResult: false) { _ in self.counts(running: 1, done: 5) }.reloads, [])
    }

    func testFailedTaskCountsAsFinished() {
        var plan = TaskPollPlan()
        let result = run(&plan) { $0 < 5 ? self.counts(running: 1, done: 0) : self.counts(running: 0, done: 0, failed: 1) }
        XCTAssertEqual(result.reloads.count, 1)
        XCTAssertEqual(result.end, result.reloads.first)
    }

    func testAnotherTaskKeepsThePlanGoing() {
        var plan = TaskPollPlan()
        var now = start
        _ = plan.start(expectsResult: true, now: now)
        XCTAssertNotNil(plan.answered(counts(running: 1, done: 0), now: now).pause)
        now.addTimeInterval(4)
        _ = plan.start(expectsResult: true, now: now)
        let step = plan.answered(counts(running: 0, done: 1), now: now)
        XCTAssertTrue(step.reloadsDocuments)
        XCTAssertNotNil(step.pause, "Die zweite Aufgabe ist vielleicht noch nicht eingetragen.")
    }

    func testGivesUpAfterManyFailures() {
        var plan = TaskPollPlan()
        _ = plan.start(expectsResult: true, now: start)
        for _ in 1..<TaskPollPlan.maximumFailures { XCTAssertEqual(plan.failed(), 15) }
        XCTAssertNil(plan.failed())
        XCTAssertFalse(plan.isRunning)
    }

    func testFollowedTaskIsAskedForQuicklyAtFirst() {
        XCTAssertLessThan(ServerTaskWait.pause(beforeQuestion: 0), 1)
        let total = (0..<BulkAction.maximumQuestions).reduce(0.0) { $0 + ServerTaskWait.pause(beforeQuestion: $1) }
        XCTAssertEqual(total, 600, accuracy: 30, "Etwa zehn Minuten.")
    }
}

// MARK: - Documents that an action takes away (D4)

final class LoadedDocumentsTests: XCTestCase {
    private func documents(_ ids: ClosedRange<Int>) -> [PaperlessDocument] { ids.map { PaperlessDocument(id: $0) } }

    private func list(_ ids: ClosedRange<Int>, count: Int, in scope: String = "alle") -> LoadedDocuments<String> {
        var list = LoadedDocuments<String>()
        list.show(documents(ids), count: count, in: scope)
        return list
    }

    func testHiddenDocumentsStayAwayWhateverIsLoaded() {
        var list = self.list(1...4, count: 90)
        let name = list.hide([2, 3])
        XCTAssertEqual(list.documents.map { $0.id }, [1, 4])
        XCTAssertEqual(list.count, 88)

        // The server has only queued the deletion and still lists them.
        list.show(documents(1...4), count: 90, in: "alle")
        XCTAssertEqual(list.documents.map { $0.id }, [1, 4])
        list.append(documents(5...6), count: 90)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 4, 5, 6])
        XCTAssertEqual(list.count, 88)

        list.finishHiding(name, areGone: true)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 4, 5, 6])
        XCTAssertEqual(list.count, 88)
    }

    func testRefusedDeletionShowsThemAgainAtTheirPlace() {
        var list = self.list(1...4, count: 4)
        let first = list.hide([2, 3]), second = list.hide([3, 4])
        XCTAssertEqual(list.documents.map { $0.id }, [1])
        list.finishHiding(first, areGone: false)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 2])
        list.finishHiding(second, areGone: false)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 2, 3, 4])
        XCTAssertEqual(list.count, 4)
        list.finishHiding(second, areGone: true)
        XCTAssertEqual(list.count, 4, "Eine Antwort zählt nur einmal.")
    }

    func testDocumentThatOnlyLeavesOneListIsStillInTheOthers() {
        var list = self.list(1...3, count: 3, in: "eingang")
        let name = list.hide([2], onlyIn: "eingang")
        XCTAssertEqual(list.documents.map { $0.id }, [1, 3])
        list.show(documents(1...3), count: 3, in: "alle")
        XCTAssertEqual(list.documents.map { $0.id }, [1, 2, 3])
        list.finishHiding(name, areGone: true)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 2, 3])
    }

    func testNextPageLeavesNoDocumentOut() {
        var list = self.list(1...40, count: 100)
        XCTAssertEqual(list.nextPage(after: 1, pageSize: 40), 2)
        list.remove([5])
        XCTAssertEqual(list.count, 99)
        // Number 41 has moved up to the first page.
        XCTAssertEqual(list.nextPage(after: 1, pageSize: 40), 1)
        list.append(documents(1...41).filter { $0.id != 5 }, count: 99)
        XCTAssertEqual(list.documents.count, 40)
        XCTAssertEqual(list.documents.last?.id, 41)
        XCTAssertEqual(list.nextPage(after: 1, pageSize: 40), 2)
    }

    func testReplacingKeepsThePlace() {
        var list = self.list(1...3, count: 9)
        list.replace(PaperlessDocument(id: 2, title: "Neu"))
        list.replace(PaperlessDocument(id: 7, title: "Fremd"))
        XCTAssertEqual(list.documents.map { $0.title }, [nil, "Neu", nil])
        XCTAssertEqual(list.count, 9)
    }

    func testLateAnswerOfAnotherSessionHidesNothing() {
        var list = self.list(1...3, count: 3)
        let old = list.hide([1])
        list.removeAll()
        list.show(documents(1...3), count: 3, in: "alle")
        let new = list.hide([2])
        XCTAssertNotEqual(old, new)
        list.finishHiding(old, areGone: true)
        XCTAssertEqual(list.documents.map { $0.id }, [1, 3])
    }

    func testMessagesAreHonest() {
        XCTAssertEqual(BulkAction.delete.message(for: .done, done: "Weg.")?.text, "Weg.")
        XCTAssertNil(BulkAction.rotate.message(for: .done, done: nil))
        for action in [BulkAction.edit, .delete, .rotate, .reprocess, .merge, .mergeAsVersions] {
            let failure = action.message(for: .failed("Kein Platz"), done: "Weg.")
            XCTAssertEqual(failure?.isError, true)
            XCTAssertTrue(failure?.text.hasSuffix("nicht") == false && failure?.text.contains("nicht") == true)
            XCTAssertTrue(failure?.text.hasSuffix(": Kein Platz") == true)
            XCTAssertEqual(action.message(for: .unconfirmed, done: "Weg.")?.isError, true)
        }
    }

    func testMergeFollowsTheOrderOfTheList() {
        XCTAssertEqual(DocumentSelection.ordered([3, 9, 1, 40], as: [40, 2, 3, 1]), [40, 3, 1, 9])
        XCTAssertEqual(DocumentSelection.numbered(["A", "B"]), "1. A\n2. B")
        XCTAssertEqual(DocumentSelection.numbered(["A", "B", "C"], limit: 2), "1. A\n2. B\n3. C")
        XCTAssertEqual(DocumentSelection.numbered(["A", "B", "C", "D"], limit: 2), "1. A\n2. B\n… und 2 weitere")
    }
}

// MARK: - What a saved change means for the list (D10)

final class DocumentListRulesTests: XCTestCase {
    private let document = PaperlessDocument(
        id: 1, correspondent: 3, documentType: 4, storagePath: 5, title: "Rechnung Mai", tags: [1, 2],
        created: "2026-05-02", archiveSerialNumber: 20
    )

    private func effect(
        _ query: DocumentQuery, sort: SortField = .created, inbox: Set<Int> = [1], textChanged: Bool = false,
        _ change: (inout DocumentTraits) -> Void
    ) -> DocumentListRules.Effect {
        let old = DocumentTraits(document)
        var new = old
        change(&new)
        return DocumentListRules(request: query.request, sortField: sort, inboxTagIDs: inbox)
            .effect(from: old, to: new, textChanged: textChanged)
    }

    func testNewTitleOnlyMattersForSearchAndSorting() {
        let rename: (inout DocumentTraits) -> Void = { $0.title = "Rechnung Juni" }
        for page in [DocumentQuery.Page.all, .inbox, .tag(1), .correspondent(3), .documentType(4)] {
            XCTAssertEqual(effect(DocumentQuery(page: page), rename), .stays)
        }
        XCTAssertEqual(effect(DocumentQuery(page: .all), sort: .title, rename), .uncertain)
        XCTAssertEqual(effect(DocumentQuery(page: .all), sort: .other("modified"), rename), .uncertain)
        XCTAssertEqual(effect(DocumentQuery(page: .all, searchText: "Mai"), rename), .uncertain)
        XCTAssertEqual(
            effect(DocumentQuery(page: .all, advanced: AdvancedFilterState(searchKind: .fulltext), searchText: "x"), rename), .uncertain
        )
    }

    func testDocumentLeavesTheFilterItNoLongerMatches() {
        XCTAssertEqual(effect(DocumentQuery(page: .inbox)) { $0.tags = [2] }, .leaves)
        XCTAssertEqual(effect(DocumentQuery(page: .inbox)) { $0.tags = [1] }, .stays)
        XCTAssertEqual(effect(DocumentQuery(page: .inbox), inbox: []) { $0.tags = [1] }, .uncertain)
        XCTAssertEqual(effect(DocumentQuery(page: .tag(2))) { $0.tags = [1] }, .leaves)
        XCTAssertEqual(effect(DocumentQuery(page: .correspondent(3))) { $0.correspondent = nil }, .leaves)
        XCTAssertEqual(effect(DocumentQuery(page: .correspondent(3))) { $0.documentType = nil }, .stays)
        XCTAssertEqual(effect(DocumentQuery(page: .documentType(4))) { $0.documentType = 9 }, .leaves)
        let without = DocumentQuery(page: .all, correspondents: QuickFilter(excluded: [8]))
        XCTAssertEqual(effect(without) { $0.correspondent = 8 }, .leaves)
        XCTAssertEqual(effect(without) { $0.correspondent = nil }, .stays)
        let number = DocumentQuery(page: .all, advanced: AdvancedFilterState(asnGt: 10))
        XCTAssertEqual(effect(number) { $0.archiveSerialNumber = 30 }, .stays)
        XCTAssertEqual(effect(number) { $0.archiveSerialNumber = 5 }, .leaves)
        XCTAssertEqual(effect(number) { $0.archiveSerialNumber = nil }, .leaves)
    }

    func testNewDateChangesPlaceOrFilter() {
        XCTAssertEqual(effect(DocumentQuery(page: .all)) { $0.created = "2026-05-03" }, .uncertain)
        XCTAssertEqual(effect(DocumentQuery(page: .all), sort: .added) { $0.created = "2026-05-03" }, .stays)
        let may = DocumentQuery(page: .all, advanced: AdvancedFilterState(createdFrom: "2026-05-01", createdTo: "2026-05-31"))
        XCTAssertEqual(effect(may, sort: .added) { $0.created = "2026-05-31" }, .stays)
        XCTAssertEqual(effect(may, sort: .added) { $0.created = "2026-06-01" }, .leaves)
    }

    func testTextOnlyMattersWhereItIsSearched() {
        XCTAssertEqual(effect(DocumentQuery(page: .all), textChanged: true) { _ in }, .stays)
        XCTAssertEqual(effect(DocumentQuery(page: .all, searchText: "Mai"), textChanged: true) { _ in }, .uncertain)
        XCTAssertEqual(effect(DocumentQuery(page: .all, searchText: "Mai")) { $0.tags = [] }, .stays)
    }

    /// No filter the app can send is taken for one that never changes anything.
    func testEveryFilterNoticesAChangeOfItsField() {
        let changed: (inout DocumentTraits) -> Void = {
            $0 = DocumentTraits(PaperlessDocument(
                id: 1, correspondent: 77, documentType: 77, storagePath: 77, title: "Anders", tags: [77], created: "1999-09-09",
                customFields: [CustomFieldInstance(field: 1, value: .int(1))], owner: 99
            ))
        }
        let independent = [
            FilterRuleID.addedBefore, FilterRuleID.addedAfter, FilterRuleID.addedTo, FilterRuleID.addedFrom,
            FilterRuleID.mimeType, FilterRuleID.hasDuplicates, FilterRuleID.fulltextMoreLike
        ]
        for type in FilterRules.allRuleTypes where !independent.contains(type.id) {
            let value: String
            switch type.datatype {
            case "string": value = type.id == FilterRuleID.customFieldsQuery ? #"[1,"exists",false]"# : "Rechnung"
            case "date": value = [FilterRuleID.createdBefore, FilterRuleID.createdTo].contains(type.id) ? "1990-01-01" : "2026-01-01"
            case "boolean": value = [FilterRuleID.hasAnyTag, FilterRuleID.asnIsNull].contains(type.id) ? "false" : "true"
            default: value = type.filtervar.hasSuffix("none") ? "77" : "4"
            }
            let view = SavedView(id: 1, name: "", filterRules: [FilterRule(ruleType: type.id, value: value)])
            XCTAssertNotEqual(
                effect(DocumentQuery(page: .savedView(view)), sort: .added, textChanged: true, changed), .stays, "Regel \(type.id)"
            )
        }
    }

    func testBulkActionsAreForeseen() {
        let known = DocumentTraits(document)
        XCTAssertEqual(known.applying(.removeTag, ["tag": .int(1)]).tags, [2])
        XCTAssertEqual(known.applying(.addTag, ["tag": .int(9)]).tags, [1, 2, 9])
        XCTAssertNil(known.applying(.setCorrespondent, ["correspondent": .null]).correspondent)
        XCTAssertEqual(known.applying(.setDocumentType, ["document_type": .int(8)]).documentType, 8)
        XCTAssertEqual(known.applying(.setStoragePath, ["storage_path": .int(8)]).storagePath, 8)
        XCTAssertEqual(known.applying(.runWorkflow, [:]), known)
    }
}
