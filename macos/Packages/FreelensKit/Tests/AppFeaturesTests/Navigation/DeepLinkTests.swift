/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SidecarClient
import Testing

@testable import AppFeatures

@Suite struct DeepLinkParsingTests {
  @Test(arguments: [
    ("freelens://app/preferences?highlight=proxy", DeepLink.preferences(highlight: "proxy")),
    ("freelens://app/preferences", .preferences(highlight: nil)),
    ("freelens://app/preferences/other?highlight=a+b", .preferences(highlight: "a b")),
    ("freelens://app/", .root(tail: nil)),
    ("freelens://app", .root(tail: nil)),
    ("freelens://app/unknown/action", .root(tail: "unknown/action")),
    ("freelens://app/landing", .catalog(group: nil, kind: nil)),
    ("freelens://app/landing/extra", .catalog(group: nil, kind: nil)),
    ("freelens://app/landing/view/entity.k8slens.dev/KubernetesCluster",
      .catalog(group: "entity.k8slens.dev", kind: "KubernetesCluster")),
    ("freelens://app/cluster", .addCluster),
    ("freelens://app/cluster/abc", .cluster(id: "abc")),
    ("freelens://app/cluster/abc/", .cluster(id: "abc")),
    ("freelens://app/cluster/abc/settings", .clusterSettings(id: "abc")),
    ("freelens://app/cluster/abc/other", .cluster(id: "abc")),
    ("freelens://app/entity/abc/settings", .entitySettings(entityId: "abc")),
    ("freelens://app/entity/abc", .root(tail: "entity/abc")),
    ("freelens://app/extensions", .extensions(tab: nil)),
    ("freelens://app/extensions/installed", .extensions(tab: "installed")),
    ("freelens://app/extensions/marketplace", .extensions(tab: "marketplace")),
    ("freelens://app/extensions/other", .extensions(tab: nil)),
    ("freelens://app/extensions/install", .extensions(tab: nil)),
    ("freelens://app/extensions/install/@freelensapp/example?version=1.2.3",
      .installExtension(name: "@freelensapp/example", version: "1.2.3")),
    ("freelens://app/extensions/install/example", .installExtension(name: "example", version: nil)),
    ("freelens://app/extensions/install/@example", .installExtension(name: "@example", version: nil)),
    ("freelens://app/Preferences?highlight=x", .preferences(highlight: "x")),
  ])
  func routesAnAppLink(link: String, expected: DeepLink) {
    #expect(DeepLink(link) == expected)
  }

  @Test func passesAnExtensionLinkOnWhole() {
    let link = "freelens://extension/@freelensapp/example/path?x=1"
    #expect(DeepLink(link) == .extensionRoute(url: link))
  }

  @Test(arguments: [
    ("freelens://other/x", "invalid host"),
    ("freelens:///x", "invalid host"),
    ("freelens://APP/x", "invalid host"),
    ("freelens://app:1/preferences", "invalid host"),
    ("https://app/x", "invalid protocol"),
    ("not a url", "TypeError: Invalid URL"),
  ])
  func refusesALinkItCannotRoute(link: String, error: String) {
    #expect(DeepLink(link) == .invalid(error: error))
  }
}

@Suite struct ZoomStepsTests {
  @Test func movesToTheNextAndPreviousStep() {
    #expect(ZoomSteps.next(after: 100) == 110)
    #expect(ZoomSteps.previous(before: 100) == 90)
    #expect(ZoomSteps.next(after: 105) == 110)
    #expect(ZoomSteps.previous(before: 105) == 100)
  }

  @Test func stopsAtTheEnds() {
    #expect(ZoomSteps.next(after: 200) == 200)
    #expect(ZoomSteps.previous(before: 67) == 67)
  }

  @Test func readsTheStoredZoomAsElectronDoes() {
    #expect(ZoomSteps.stored(nil) == 100)
    #expect(ZoomSteps.stored(123) == 100)
    #expect(ZoomSteps.stored(150) == 150)
    #expect(ZoomSteps.factor(for: 125) == 1.25)
  }
}

@MainActor
@Suite struct DeepLinkRouterTests {
  let model = ShellModel()
  let messaging = FakeMessaging()

  func makeRouter() -> DeepLinkRouter {
    let router = DeepLinkRouter(model: model)
    router.catalogTimeout = .milliseconds(100)
    return router
  }

  func entity(_ uid: String, kind: String = "KubernetesCluster") -> CatalogEntitySummary {
    CatalogEntitySummary(uid: uid, name: uid, kind: kind)
  }

  @Test func opensThePagesOfTheAppLinks() async {
    let router = makeRouter()
    var shown = 0
    router.showWindow = { shown += 1 }
    router.open("freelens://app/preferences?highlight=proxy")
    await waitUntil { model.navigator.current == .preferences(tab: "proxy") }
    #expect(model.navigator.current == .preferences(tab: "proxy"))
    router.open("freelens://app/landing/view/g/k")
    await waitUntil { model.navigator.current == .catalog(group: "g", kind: "k") }
    #expect(model.navigator.current == .catalog(group: "g", kind: "k"))
    router.open("freelens://app/cluster")
    await waitUntil { model.navigator.current == .addCluster }
    #expect(model.navigator.current == .addCluster)
    #expect(shown == 3)
  }

  @Test func doesNothingForPreferencesWithoutATab() async {
    let router = makeRouter()
    router.open("freelens://app/preferences")
    router.open("freelens://app/extensions/marketplace")
    await waitUntil { model.navigator.current == .extensions(tab: "marketplace") }
    #expect(model.navigator.current == .extensions(tab: "marketplace"))
    #expect(model.navigator.canGoBack)
    model.navigator.goBack()
    #expect(model.navigator.current == .welcome)
  }

  @Test func opensTheCatalogAndSaysSoForAnUnknownAction() async {
    let router = makeRouter()
    router.open("freelens://app/nothing/here")
    await waitUntil { model.navigator.current == .catalog() }
    #expect(model.navigator.current == .catalog())
    #expect(model.notifications.notifications.map(\.spokenText) == [
      "Unknown Action for freelens://app/nothing/here. Are you on the latest version?"
    ])
  }

  @Test func opensAClusterOnceTheCatalogHasLoaded() async {
    let router = makeRouter()
    router.open("freelens://app/cluster/c1")
    try? await Task.sleep(for: .milliseconds(30))
    #expect(model.navigator.current == .welcome)
    model.setEntities([entity("c1")])
    await waitUntil { model.navigator.current == .cluster(id: "c1") }
    #expect(model.navigator.current == .cluster(id: "c1"))
  }

  @Test func opensTheSettingsOfAClusterFromBothLinks() async {
    model.setEntities([entity("c1")])
    let router = makeRouter()
    router.open("freelens://app/cluster/c1/settings")
    await waitUntil { model.navigator.current == .entitySettings(entityId: "c1") }
    #expect(model.navigator.current == .entitySettings(entityId: "c1"))
    router.open("freelens://app/entity/c1/settings")
    router.open("freelens://app/cluster/c1")
    await waitUntil { model.navigator.current == .cluster(id: "c1") }
    #expect(model.navigator.current == .cluster(id: "c1"))
  }

  @Test func saysSoForAnUnknownEntity() async {
    model.setEntities([entity("c1")])
    let router = makeRouter()
    router.open("freelens://app/entity/nope/settings")
    router.open("freelens://app/cluster/nope")
    await waitUntil { model.notifications.notifications.count == 2 }
    #expect(model.navigator.current == .welcome)
    #expect(model.notifications.notifications.map(\.spokenText) == [
      "Unknown catalog entity nope.", "Unknown catalog entity nope.",
    ])
  }

  @Test func opensTheExtensionsPageAndStartsTheInstall() async {
    let router = makeRouter()
    var installed: [String] = []
    router.installExtension = { name, version in installed.append("\(name) \(version ?? "-")") }
    router.open("freelens://app/extensions/install/@a/b?version=2")
    await waitUntil { !installed.isEmpty }
    #expect(model.navigator.current == .extensions())
    #expect(installed == ["@a/b 2"])
  }

  @Test func showsAnErrorForALinkItCannotRoute() async {
    let router = makeRouter()
    router.open("freelens://wrong/x")
    await waitUntil { !model.notifications.notifications.isEmpty }
    let notification = model.notifications.notifications.first
    #expect(notification?.status == .error)
    #expect(notification?.spokenText == "Failed to route freelens://wrong/x.\nError: invalid host")
  }

  @Test func sendsAnExtensionLinkToTheSidecar() async {
    let router = makeRouter()
    messaging.answer("protocol-handler:route freelens://extension/a/b", with: .null)
    await router.connect(to: messaging)
    router.open("freelens://extension/a/b")
    try? await Task.sleep(for: .milliseconds(50))
    // The request is answered, so no failure shows, and the app does not navigate for it.
    #expect(model.navigator.current == .welcome)
    #expect(model.notifications.notifications.isEmpty)
  }

  @Test func keepsAnExtensionLinkUntilTheSidecarIsConnected() async {
    let router = makeRouter()
    router.open("freelens://extension/a/b")
    try? await Task.sleep(for: .milliseconds(30))
    messaging.answer("protocol-handler:route freelens://extension/a/b", with: .null)
    await router.connect(to: messaging)
    #expect(model.notifications.notifications.isEmpty)
  }

  @Test func showsWhatTheSidecarSaysAboutALink() async {
    let router = makeRouter()
    await router.connect(to: messaging)
    messaging.push(["invalid host", "freelens://x/y"], on: DeepLinkChannels.invalid)
    messaging.push(["freelens://extension/a", "no-extension"], on: DeepLinkChannels.extensionAttempt)
    messaging.push(["freelens://extension/b", "matched"], on: DeepLinkChannels.extensionAttempt)
    await waitUntil { model.notifications.notifications.count == 2 }
    let notifications = model.notifications.notifications
    #expect(notifications.map(\.status).sorted { $0.rawValue < $1.rawValue } == [.error, .info])
    #expect(notifications.contains { $0.spokenText.hasPrefix("Missing extension for action freelens://extension/a") })
    #expect(notifications.contains { $0.spokenText.hasSuffix("Failed to route freelens://x/y.\nError: invalid host") })
  }

  @Test func readsTheZoomOfTheUserStore() {
    model.applyUserStore(["preferences": ["zoom": 125]])
    #expect(model.zoom == 125)
    model.applyUserStore(["preferences": [:]])
    #expect(model.zoom == 100)
  }

  @Test func opensTheLicensesRoute() {
    #expect(ShellRoute(path: "/licenses") == .licenses)
    #expect(ShellRoute.licenses.path == "/licenses")
  }
}
