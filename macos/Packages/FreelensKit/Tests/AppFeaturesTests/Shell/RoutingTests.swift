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
    ("/extension/freelensapp--example", .extensionPage(.init(extensionId: "freelensapp--example"))),
    (
      "/extension/freelensapp--example/details?name=a%20b&ns=default",
      .extensionPage(
        .init(
          extensionId: "freelensapp--example", pageId: "details",
          query: [.init(name: "name", value: "a b"), .init(name: "ns", value: "default")]))
    ),
    ("//extension//ext//page", .extensionPage(.init(extensionId: "ext", pageId: "page"))),
    ("/extension/ext?url=a//b", .extensionPage(.init(extensionId: "ext", query: [.init(name: "url", value: "a//b")]))),
  ])
  func parsesThePathsOfTheElectronRoutes(path: String, route: ShellRoute) {
    #expect(ShellRoute(path: path) == route)
  }

  @Test(arguments: ["/pods", "/extension", "/cluster", "/cluster/a/b", "/entity/a", "/entity/a/other", "/catalog/a/b/c", "/nothing"])
  func refusesAnUnknownPath(path: String) {
    #expect(ShellRoute(path: path) == nil)
  }

  @Test(arguments: [
    ShellRoute.welcome, .catalog(), .catalog(group: "g"), .catalog(group: "g", kind: "K"), .addCluster,
    .cluster(id: "id with space/and slash"), .entitySettings(entityId: "e"), .extensions(), .extensions(tab: "t"),
    .preferences(), .preferences(tab: "proxy"), .terminal,
    .extensionPage(.init(extensionId: "e x", pageId: "a/b", query: [.init(name: "q", value: "1&2")])),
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

  @Test func sanitizesTheNameOfAnExtension() {
    #expect(ExtensionPageRoute(extensionName: "@freelensapp/example", pageId: "p").path == "/extension/freelensapp--example/p")
  }

  @Test func anExtensionPageOfAClusterStaysInTheClusterFrame() {
    let route = ShellRoute.extensionPage(.init(extensionId: "ext", pageId: "p"), clusterId: "c1")
    #expect(route.path == "/cluster/c1")
    #expect(route.clusterId == "c1")
    #expect(route.clusterPage == "/extension/ext/p")
  }

  @Test func matchesALinkThatStartsItsPath() {
    #expect(ShellRoute.catalog(group: "g", kind: "K").matches(path: "/catalog"))
    #expect(ShellRoute.welcome.matches(path: "/welcome"))
    #expect(!ShellRoute.welcome.matches(path: "/catalog"))
    #expect(!ShellRoute.catalog().matches(path: "/catalog/g"))
    let page = ShellRoute.extensionPage(.init(extensionId: "ext", pageId: "p", query: [.init(name: "a", value: "1")]))
    #expect(page.matches(path: "/extension/ext/p"))
  }
}

@MainActor
@Suite struct NavigatorTests {
  @Test func opensAnExtensionPageInsideTheCluster() {
    let navigator = Navigator()
    navigator.navigate(toClusterPage: "/extension/ext/p?x=1", in: "c1")
    #expect(
      navigator.current == .extensionPage(.init(extensionId: "ext", pageId: "p", query: [.init(name: "x", value: "1")]), clusterId: "c1"))
    navigator.navigate(toClusterPage: "/pods", in: "c1")
    #expect(navigator.current == .cluster(id: "c1", page: "/pods"))
  }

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
