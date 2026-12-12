/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import DesignSystem

@Suite struct ListSortingTests {
  @Test func sortsNumbersAscending() {
    #expect(ListSorting.sorted([1, 2, 4, 3], by: { .number(Double($0)) }, direction: .asc) == [1, 2, 3, 4])
  }

  @Test func sortsNumbersDescending() {
    #expect(ListSorting.sorted([1, 2, 4, 3], by: { .number(Double($0)) }, direction: .desc) == [4, 3, 2, 1])
  }

  @Test func sortsStringsWithNumbersNaturally() {
    let sorted = ListSorting.sorted(["job10", "job5", "job12", "job1"], by: { .text($0) }, direction: .asc)
    #expect(sorted == ["job1", "job5", "job10", "job12"])
  }

  @Test func sortsEachPartOfAList() {
    let items = ["a", "c", "b.1", "b.2", "d"]
    let sorted = ListSorting.sorted(
      items, by: { .list($0.split(separator: ".").map { .text(String($0)) }) }, direction: .desc)
    #expect(sorted == ["d", "c", "b.2", "b.1", "a"])
  }

  @Test func keepsOrderOfEqualKeys() {
    let items = [("a", 1), ("b.1", 3), ("c", 2), ("b.2", 4), ("d", 5), ("b.2", -10)]
    let sorted = ListSorting.sorted(
      items, by: { .list($0.0.split(separator: ".").map { .text(String($0)) }) }, direction: .asc)
    #expect(sorted.map(\.1) == [1, 3, 4, -10, 2, 5])
  }

  @Test func putsShorterListFirstInBothDirections() {
    let short = SortKey.list([.text("b")])
    let long = SortKey.list([.text("b"), .text("1")])
    #expect(SortKey.compare(short, long, direction: .asc) == .orderedAscending)
    #expect(SortKey.compare(short, long, direction: .desc) == .orderedAscending)
  }

  @Test func putsMissingValuesFirst() {
    #expect(SortKey.compare(.none, .text("")) == .orderedAscending)
    #expect(SortKey.compare(.none, .number(-1)) == .orderedAscending)
    #expect(SortKey.compare(.optional(nil), .none) == .orderedSame)
  }

  @Test func sortsDatesInTimeOrder() {
    let early = Date(timeIntervalSince1970: 10)
    let late = Date(timeIntervalSince1970: 20)
    #expect(SortKey.compare(.date(early), .date(late)) == .orderedAscending)
  }

  @Test func comparatorReversesForReverseOrder() {
    let comparator = ColumnComparator<Int>(columnId: "n", order: .reverse) { .number(Double($0)) }
    #expect([1, 3, 2].sorted(using: comparator) == [3, 2, 1])
  }

  @Test func comparatorsOfSameColumnAndOrderAreEqual() {
    let first = ColumnComparator<Int>(columnId: "n") { .number(Double($0)) }
    let second = ColumnComparator<Int>(columnId: "n") { _ in .none }
    #expect(first == second)
  }
}

@Suite struct ListSortParamsTests {
  @Test func newColumnSortsAscending() {
    let params = ListSortParams(sortBy: "name", orderBy: .desc).toggled(column: "age")
    #expect(params == ListSortParams(sortBy: "age", orderBy: .asc))
  }

  @Test func sameColumnFlipsDirection() {
    let ascending = ListSortParams().toggled(column: "name")
    #expect(ascending.orderBy == .asc)
    #expect(ascending.toggled(column: "name").orderBy == .desc)
    #expect(ascending.toggled(column: "name").toggled(column: "name").orderBy == .asc)
  }

  @Test func encodesAsStoredTableSettings() throws {
    let data = try JSONEncoder().encode(ListSortParams(sortBy: "name", orderBy: .desc))
    let object = try JSONSerialization.jsonObject(with: data) as? [String: String]
    #expect(object == ["sortBy": "name", "orderBy": "desc"])
    let decoded = try JSONDecoder().decode(ListSortParams.self, from: Data(#"{"sortBy":"age","orderBy":"asc"}"#.utf8))
    #expect(decoded == ListSortParams(sortBy: "age", orderBy: .asc))
  }
}
