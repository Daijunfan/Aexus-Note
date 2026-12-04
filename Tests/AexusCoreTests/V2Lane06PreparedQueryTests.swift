import Foundation
import XCTest
import AexusCore

final class V2Lane06PreparedQueryTests: XCTestCase {
    func testNumericTextAndFormattedTextKeepDistinctFilterSemantics() {
        let points = DatabasePropertySchema(name: "Points", type: .number)
        let database = makeDatabase(properties: [points])
        let numeric = makeItem("Numeric", database: database, values: [points.id: .number(2.346)])
        let numericText = makeItem("Numeric text", database: database, values: [points.id: .text(" 02 ")])
        let words = makeItem("Words", database: database, values: [points.id: .text("two")])
        let missing = makeItem("Missing", database: database)
        let falseValue = makeItem("Boolean false", database: database, values: [points.id: .checkbox(false)])
        let cases: [(WorkspaceItem, DatabaseFilterOperator, String, Bool)] = [
            (numericText, .equals, "2", true),
            (numericText, .startsWith, "02", false),
            (numeric, .equals, "2.346", true),
            (numeric, .contains, "2.35", true),
            (numeric, .contains, "2.346", false),
            (missing, .isEmpty, "", true),
            (falseValue, .equals, "bogus", true),
            (falseValue, .equals, "2", false)
        ]
        for (item, op, operand, expected) in cases {
            XCTAssertEqual(
                DatabaseV2QueryEngine.matchesFilterRule(
                    item: item,
                    rule: FilterRule(propertyId: points.id, op: op, value: operand),
                    database: database,
                    now: fixedNow
                ),
                expected,
                "\(item.title), \(op), operand: \(operand)"
            )
        }
        XCTAssertEqual(
            queryIDs(
                [missing, words, numeric, numericText],
                database: database,
                group: FilterGroup(rules: [
                    FilterRule(propertyId: points.id, op: .greaterThanOrEqual, value: " 2 ")
                ]),
                sorts: [SortRule(propertyId: points.id, ascending: true)]
            ),
            [numericText.id, numeric.id]
        )
    }

    func testDateKeysStayExactAndDateLookingTextIsNotCoerced() throws {
        let property = DatabasePropertySchema(name: "When", type: .date)
        let database = makeDatabase(properties: [property])
        // Date keeps this difference near its reference epoch; numeric tolerance must not erase it.
        let earlierDate = Date(timeIntervalSinceReferenceDate: 0)
        let laterDate = Date(timeIntervalSinceReferenceDate: 0.5e-9)
        XCTAssertLessThan(earlierDate, laterDate)
        let later = makeItem(
            "Later", database: database, values: [property.id: .date(laterDate)], sortOrder: 0
        )
        let earlier = makeItem(
            "Earlier", database: database, values: [property.id: .date(earlierDate)], sortOrder: 1
        )
        XCTAssertEqual(
            DatabaseV2QueryEngine.sortItems(
                [later, earlier], rules: [SortRule(propertyId: property.id, ascending: true)],
                database: database, now: fixedNow
            ).map(\.id),
            [earlier.id, later.id]
        )

        let parsedDate = try XCTUnwrap(DatabaseFormulaEvaluator.parseFlexibleDate("2026-01-02"))
        let actualDate = makeItem("Actual date", database: database, values: [property.id: .date(parsedDate)])
        let text = makeItem("Date-looking text", database: database, values: [property.id: .text("2026-01-02")])
        let before = FilterRule(propertyId: property.id, op: .before, value: "2026-01-03")
        XCTAssertTrue(DatabaseV2QueryEngine.matchesFilterRule(
            item: actualDate, rule: before, database: database, now: fixedNow
        ))
        XCTAssertFalse(DatabaseV2QueryEngine.matchesFilterRule(
            item: text, rule: before, database: database, now: fixedNow
        ))
        XCTAssertTrue(DatabaseV2QueryEngine.matchesFilterRule(
            item: text,
            rule: FilterRule(propertyId: property.id, op: .equals, value: "2026-01-02"),
            database: database, now: fixedNow
        ))
        XCTAssertEqual(
            queryIDs([text, actualDate], database: database, group: FilterGroup(rules: [before])),
            [actualDate.id]
        )
    }

    func testSortTiesPreserveManualOrderCreationDateAndInputStability() {
        let points = DatabasePropertySchema(name: "Points", type: .number)
        let database = makeDatabase(properties: [points])
        let early = Date(timeIntervalSinceReferenceDate: 100)
        let late = Date(timeIntervalSinceReferenceDate: 200)
        let values: [UUID: PropertyValue] = [points.id: .number(10)]
        let manualFirst = makeItem(
            "Manual first", database: database, values: values, sortOrder: 0, createdAt: late
        )
        let createdFirst = makeItem(
            "Created first", database: database, values: values, sortOrder: 1, createdAt: early
        )
        let tieA = makeItem("Tie A", database: database, values: values, sortOrder: 1, createdAt: late)
        let tieB = makeItem("Tie B", database: database, values: values, sortOrder: 1, createdAt: late)
        let input = [tieB, createdFirst, manualFirst, tieA]
        let expected = [manualFirst.id, createdFirst.id, tieB.id, tieA.id]
        let ruleSets: [[SortRule]] = [
            [],
            [SortRule(propertyId: points.id, ascending: true)],
            [SortRule(propertyId: points.id, ascending: false)]
        ]
        for rules in ruleSets {
            XCTAssertEqual(
                DatabaseV2QueryEngine.sortItems(input, rules: rules, database: database, now: fixedNow).map(\.id),
                expected
            )
        }

        let almostTen = makeItem(
            "Almost ten", database: database,
            values: [points.id: .number(10 + 0.5e-9)], sortOrder: 0
        )
        let exactTen = makeItem(
            "Exact ten", database: database, values: [points.id: .number(10)], sortOrder: 1
        )
        for ascending in [true, false] {
            XCTAssertEqual(
                DatabaseV2QueryEngine.sortItems(
                    [exactTen, almostTen], rules: [SortRule(propertyId: points.id, ascending: ascending)],
                    database: database, now: fixedNow
                ).map(\.id),
                [almostTen.id, exactTen.id]
            )
        }
    }

    func testDescendingSortKeepsExistingNilPlacementForPropertyAndDueDate() {
        let points = DatabasePropertySchema(name: "Points", type: .number)
        let database = makeDatabase(properties: [points])
        let one = makeItem(
            "One", database: database, values: [points.id: .number(1)],
            dueDate: Date(timeIntervalSinceReferenceDate: 100)
        )
        let three = makeItem(
            "Three", database: database, values: [points.id: .number(3)],
            dueDate: Date(timeIntervalSinceReferenceDate: 300)
        )
        let missing = makeItem("Missing", database: database)
        let input = [one, missing, three]
        let fields: [FilterFieldTarget] = [.property(points.id), .dueDate]
        for field in fields {
            XCTAssertEqual(
                DatabaseV2QueryEngine.sortItems(
                    input, rules: [SortRule(field: field, ascending: true)],
                    database: database, now: fixedNow
                ).map(\.id),
                [one.id, three.id, missing.id]
            )
            XCTAssertEqual(
                DatabaseV2QueryEngine.sortItems(
                    input, rules: [SortRule(field: field, ascending: false)],
                    database: database, now: fixedNow
                ).map(\.id),
                [missing.id, three.id, one.id]
            )
        }
    }

    func testEmptyORSubgroupsAreIgnoredButAnEntirelyEmptyGroupMatches() {
        let database = makeDatabase(properties: [])
        let matching = makeItem("Match", database: database)
        let other = makeItem("Other", database: database)
        let inactive = FilterGroup(
            conjunction: .or,
            rules: [
                FilterRule(field: .title, op: .contains, value: " \n "),
                FilterRule(field: .title, op: .equals, value: "Other", isEnabled: false)
            ],
            subgroups: [FilterGroup(conjunction: .and)]
        )
        let group = FilterGroup(
            conjunction: .or,
            rules: [FilterRule(field: .title, op: .equals, value: "Match")],
            subgroups: [inactive]
        )
        XCTAssertTrue(inactive.isEmpty)
        XCTAssertEqual(queryIDs([other, matching], database: database, group: group), [matching.id])
        XCTAssertTrue(DatabaseV2QueryEngine.matchesFilterGroup(
            item: other, group: inactive, database: database, now: fixedNow
        ))
        XCTAssertEqual(
            queryIDs(
                [other, matching], database: database,
                group: FilterGroup(conjunction: .or, subgroups: [inactive])
            ),
            [other.id, matching.id]
        )
    }

    func testPreparedSchemaAndSelectOptionsKeepFirstMatchSemantics() {
        let propertyId = UUID()
        let alphaId = UUID()
        let zuluId = UUID()
        let first = DatabasePropertySchema(
            id: propertyId, name: "First", type: .select,
            options: [
                PropertyOption(id: alphaId, label: "Alpha"),
                PropertyOption(id: alphaId, label: "Ignored duplicate"),
                PropertyOption(id: zuluId, label: "Zulu")
            ]
        )
        let later = DatabasePropertySchema(
            id: propertyId, name: "Later duplicate", type: .select,
            options: [
                PropertyOption(id: alphaId, label: "Zulu"),
                PropertyOption(id: zuluId, label: "Alpha")
            ]
        )
        let database = makeDatabase(properties: [first, later])
        let alpha = makeItem("Alpha item", database: database, values: [propertyId: .select(alphaId)])
        let zulu = makeItem("Zulu item", database: database, values: [propertyId: .select(zuluId)])
        XCTAssertEqual(
            DatabaseV2QueryEngine.extractFieldValue(
                field: .property(propertyId), item: alpha, database: database, now: fixedNow
            ),
            .text("Alpha")
        )
        XCTAssertEqual(
            queryIDs(
                [zulu, alpha], database: database,
                group: FilterGroup(rules: [
                    FilterRule(propertyId: propertyId, op: .equals, value: "Alpha")
                ])
            ),
            [alpha.id]
        )
        XCTAssertEqual(
            DatabaseV2QueryEngine.sortItems(
                [zulu, alpha], rules: [SortRule(propertyId: propertyId, ascending: true)],
                database: database, now: fixedNow
            ).map(\.id),
            [alpha.id, zulu.id]
        )
    }

    private var fixedNow: Date { Date(timeIntervalSinceReferenceDate: 10_000) }

    private func makeDatabase(properties: [DatabasePropertySchema]) -> WorkspaceDatabase {
        WorkspaceDatabase(
            title: "Prepared query fixtures",
            columns: [KanbanColumn(name: "Stage", sortOrder: 0)],
            properties: properties, createdAt: fixedNow, updatedAt: fixedNow
        )
    }

    private func makeItem(
        _ title: String,
        database: WorkspaceDatabase,
        values: [UUID: PropertyValue] = [:],
        sortOrder: Int = 0,
        createdAt: Date = Date(timeIntervalSinceReferenceDate: 10_000),
        dueDate: Date? = nil
    ) -> WorkspaceItem {
        WorkspaceItem(
            databaseId: database.id, title: title, columnId: database.columns[0].id,
            sortOrder: sortOrder, dueDate: dueDate, propertyValues: values,
            createdAt: createdAt, updatedAt: createdAt
        )
    }

    private func queryIDs(
        _ items: [WorkspaceItem],
        database: WorkspaceDatabase,
        group: FilterGroup = FilterGroup(),
        sorts: [SortRule] = []
    ) -> [UUID] {
        DatabaseV2QueryEngine.queryItems(
            items: items, database: database,
            config: DatabaseAdvancedConfig(filterGroup: group, sortRules: sorts),
            now: fixedNow
        ).map(\.id)
    }
}
