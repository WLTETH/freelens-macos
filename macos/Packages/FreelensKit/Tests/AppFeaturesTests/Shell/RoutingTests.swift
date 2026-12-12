/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import AppFeatures

@Suite struct ShellRouteTests {
  @Test(arguments: [
    ("/", ShellRoute.welcome),
    ("/welcome", .welcome),
    ("/catalog", .catalog()),
    ("/catalog/entity.k8slens.dev", .catalog(group: "entity.k8slens.dev")),
    ("/catalog/entity.k8slens.dev/KubernetesCluster", .catalog(group: "entity.k8slens.dev", kind: "KubernetesCluster")),
    ("/add-cluster", .addCluster),
    ("/cluster/abc123", .cluster(id: "abc123")),
    ("/entity/abc123/settings", .entitySettings(entityId: "abc123")),
    ("/extensions", .extensions()),
    ("/extensions/installed", .extensions(tab: "installed")),
    ("/preferences", .preferences()),
    ("/preferences/kubernetes", .preferences(tab: "kubernetes")),
    ("/terminal", .terminal),
    ("/preferences/app?highlight=proxy#x", .preferences(tab: "app")),
  ])
  func parsesThePathsOfTheElectronRoutes(path: String, route: ShellRoute) {
    #expect(ShellRoute(path: path) == route)
  }

  @Test(arguments: ["/pods", "/cluster", "/cluster/a/b", "/entity/a", "/entity/a/other", "/catalog/a/b/c", "/nothing"])
  func refusesAnUnknownPath(path: String) {
    #expect(ShellRoute(path: path) == nil)
  }

  @Test(arguments: [
    ShellRoute.welcome, .catalog(), .catalog(group: "g"), .catalog(group: "g", kind: "K"), .addCluster,
    .cluster(id: "id with space/and slash"), .entitySettings(entityId: "e"), .extensions(), .extensions(tab: "t"),
    .preferences(), .preferences(tab: "proxy"), .terminal,
  ])
  func pathRoundTrips(route: ShellRoute) {
    #expect(ShellRoute(path: route.path) == route)
  }

  @Test func encodesSegments() {
    #expect(ShellRoute.cluster(id: "a/b c").path == "/cluster/a%2Fb%20c")
  }

  @Test func clusterPathLeavesOutThePageOfTheFrame() {
    #expect(ShellRoute.cluster(id: "c1", page: "/pods").path == "/cluster/c1")
    #expect(ShellRoute.cluster(id: "c1", page: "/pods").clusterId == "c1")
  }

  @Test func matchesALinkThatStartsItsPath() {
    #expect(ShellRoute.catalog(group: "g", kind: "K").matches(path: "/catalog"))
    #expect(ShellRoute.welcome.matches(path: "/welcome"))
    #expect(!ShellRoute.welcome.matches(path: "/catalog"))
    #expect(!ShellRoute.catalog().matches(path: "/catalog/g"))
  }
}

@MainActor
@Suite struct NavigatorTests {
  @Test func startsAtTheWelcomePage() {
    let navigator = Navigator()
    #expect(navigator.current == .welcome)
    #expect(!navigator.canGoBack)
    #expect(!navigator.canGoForward)
  }

  @Test func goesBackAndForward() {
    let navigator = Navigator()
    navigator.navigate(to: .catalog())
    navigator.navigate(to: .cluster(id: "c"))
    navigator.goBack()
    #expect(navigator.current == .catalog())
    #expect(navigator.canGoForward)
    navigator.goBack()
    #expect(navigator.current == .welcome)
    #expect(!navigator.canGoBack)
    navigator.goForward()
    navigator.goForward()
    #expect(navigator.current == .cluster(id: "c"))
    #expect(!navigator.canGoForward)
  }

  @Test func aNewPageDropsThePagesAfterTheCurrentOne() {
    let navigator = Navigator()
    navigator.navigate(to: .catalog())
    navigator.goBack()
    navigator.navigate(to: .addCluster)
    #expect(!navigator.canGoForward)
  }

  @Test func homeDoesNothingOnTheWelcomePage() {
    let navigator = Navigator()
    navigator.goHome()
    #expect(!navigator.canGoBack)
    navigator.navigate(to: .terminal)
    navigator.goHome()
    #expect(navigator.current == .welcome)
    #expect(navigator.canGoBack)
  }

  @Test func anUnknownPathOpensTheWelcomePage() {
    let navigator = Navigator(start: .catalog())
    navigator.navigate(toPath: "/no/such/page")
    #expect(navigator.current == .welcome)
  }

  @Test func clusterPagesAreInTheHistory() {
    let navigator = Navigator()
    navigator.navigate(to: .cluster(id: "c"))
    navigator.navigate(toClusterPage: "/pods", in: "c")
    navigator.goBack()
    #expect(navigator.current == .cluster(id: "c"))
  }
}
