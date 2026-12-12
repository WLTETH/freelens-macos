/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import DesignSystem

@Suite struct SearchMatcherTests {
  @Test func matchesSubstringRegardlessOfCase() {
    #expect(SearchMatcher("Ingress-Con").matches("nginx-ingress-controller"))
  }

  @Test func matchesValueWithDashesWhenQueryHasNone() {
    #expect(SearchMatcher("nginxingress").matches("nginx-ingress-7d9f8"))
  }

  @Test func matchesDashesInQueryLiterally() {
    let matcher = SearchMatcher("nginx-ingress")
    #expect(matcher.matches("nginx-ingress-7d9f8"))
    #expect(!matcher.matches("nginxingress-7d9f8"))
  }

  @Test func matchesValueWithUnderscoresWhenQueryHasNone() {
    #expect(SearchMatcher("nginxingress").matches("nginx_ingress_controller"))
  }

  @Test func matchesUnderscoresInQueryLiterally() {
    let matcher = SearchMatcher("nginx_ingress")
    #expect(matcher.matches("nginx_ingress_controller"))
    #expect(!matcher.matches("nginx-ingress-controller"))
    #expect(!matcher.matches("nginxingress-controller"))
  }

  @Test func doesNotMatchValueMissingQuery() {
    #expect(!SearchMatcher("nginx-ingress").matches("nginx-gateway"))
  }

  @Test func matchesNumbersAsText() {
    #expect(SearchMatcher("80").matches(String(8080)))
  }
}

@Suite struct ListFilteringTests {
  struct Row {
    let name: String
    let namespace: String
  }

  let rows = [Row(name: "nginx", namespace: "default"), Row(name: "api", namespace: "backend")]

  @Test func keepsEveryItemWithoutSearch() {
    #expect(ListFiltering.search(rows, for: "", using: [{ [$0.name] }]).count == 2)
  }

  @Test func keepsEveryItemWithoutFilters() {
    #expect(ListFiltering.search(rows, for: "nginx", using: []).count == 2)
  }

  @Test func matchesAnyTextOfAnyFilter() {
    let found = ListFiltering.search(rows, for: "back", using: [{ [$0.name] }, { [$0.namespace] }])
    #expect(found.map(\.name) == ["api"])
  }
}

@Suite struct ListSummaryTests {
  @Test func countsItems() {
    #expect(ListSummary.text(total: 1, shown: 1, isFiltered: false) == "1 item")
    #expect(ListSummary.text(total: 0, shown: 0, isFiltered: false) == "0 items")
    #expect(ListSummary.text(total: 12, shown: 12, isFiltered: false) == "12 items")
  }

  @Test func showsShownOfTotalWhileFiltered() {
    #expect(ListSummary.text(total: 12, shown: 3, isFiltered: true) == "Filtered: 3 / 12")
  }
}

@Suite struct ListHeaderTests {
  @Test func searchPromptDefaultsToTheElectronPlaceholder() {
    #expect(defaultSearchPrompt == "Search...")
  }
}
