/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// The main process as far as the cluster store goes: it keeps `lens-cluster-store.json` in a data
/// directory, answers the state of the store from that file, and writes each state the app sends
/// back to it, as the core store of Electron does.
final class DiskStoreMain: ShellMessaging {
  let file: URL
  private let listeners = Mutex<[String: AsyncThrowingStream<JSONValue, Error>.Continuation]>([:])

  init(dataDirectory: URL) {
    file = dataDirectory.appending(path: "lens-cluster-store.json")
  }

  func state() throws -> JSONValue {
    try JSONValue.parse(Data(contentsOf: file))
  }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    guard channel == ShellChannels.coreStoreState, payload == .string(ClusterSettingsStore.configName) else {
      return ["callWasSuccessful": false, "error": "no handler"]
    }
    return ["callWasSuccessful": true, "response": try state()]
  }

  func send(message channel: String, payload: JSONValue) async throws {
    guard channel == ShellChannels.coreStoreToMain(ClusterSettingsStore.configName) else { return }
    try payload.serialized().write(to: file, options: .atomic)
  }

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream()
    listeners.withLock { $0[channel] = continuation }
    return stream
  }
}

extension ClusterSettingsEnvironment {
  static func stub(pathKinds: [String: PathKindAnswer] = [:]) -> ClusterSettingsEnvironment {
    ClusterSettingsEnvironment(
      pathKind: { pathKinds[$0] },
      contextNamespace: { _, _ in nil },
      metricsProviders: { _ in [] },
      pickPath: { _ in nil },
      pickIcon: { nil },
      revealInFinder: { _ in },
      openLink: { _ in })
  }
}

/// Each setting is written through the sync channel into a data directory, and a second app that
/// starts on the same directory reads the same value back.
@MainActor
@Suite struct ClusterSettingsRoundTripTests {
  let directory: URL
  let notifications = NotificationStore()
  let id = "cluster-1"

  init() throws {
    directory = FileManager.default.temporaryDirectory.appending(
      path: "freelens-t17-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let initial: JSONValue = [
      "__internal__": ["migrations": ["version": "1.0.0"]],
      "clusters": [
        [
          "id": "cluster-1", "kubeConfigPath": "/Users/me/.kube/config", "contextName": "kind-kind",
          "preferences": ["clusterName": "Kind", "somethingNew": ["keep": true]],
          "metadata": ["version": "v1.30.0"], "labels": ["env": "dev"],
        ],
        ["id": "cluster-2", "kubeConfigPath": "/x", "contextName": "other"],
      ],
    ]
    try initial.serialized().write(to: directory.appending(path: "lens-cluster-store.json"))
  }

  /// Starts an app on the data directory: it loads the store from the file.
  func start(pathKinds: [String: PathKindAnswer] = [:]) async -> (ClusterSettingsActions, ClusterSettingsStore) {
    let main = DiskStoreMain(dataDirectory: directory)
    let store = ClusterSettingsStore()
    await store.connect(to: main)
    let actions = ClusterSettingsActions(
      store: store, environment: .stub(pathKinds: pathKinds), notifications: notifications)
    return (actions, store)
  }

  /// What the file holds for the preferences of the cluster, as a second start reads it.
  func reload() async -> ClusterPreferences {
    let (_, store) = await start()
    return store.model.preferences(of: id) ?? ClusterPreferences()
  }

  func settle(_ store: ClusterSettingsStore) async {
    // The send of the last change runs in a task of its own.
    try? await Task.sleep(for: .milliseconds(100))
  }

  @Test func loadsTheStoreFromTheDataDirectory() async {
    let (_, store) = await start()
    #expect(store.isLoaded)
    #expect(store.model.contains(id))
    #expect(store.model.kubeConfigPath(of: id) == "/Users/me/.kube/config")
    #expect(store.model.contextName(of: id) == "kind-kind")
    #expect(store.model.preferences(of: id)?.clusterName == "Kind")
  }

  @Test func generalSettingsRoundTrip() async {
    let (actions, store) = await start()
    actions.saveName("Production", of: id)
    actions.saveShortName("  PR  ", of: id)
    actions.setIcon("hsl(215, 60%, 27%)", of: id)
    await settle(store)
    var saved = await reload()
    #expect(saved.clusterName == "Production")
    #expect(saved.iconShortName == .value("PR"))
    #expect(saved.icon == .value("hsl(215, 60%, 27%)"))

    actions.setIcon("data:image/png;base64,AAAA", of: id)
    actions.saveShortName("   ", of: id)
    await settle(store)
    saved = await reload()
    #expect(saved.icon == .value("data:image/png;base64,AAAA"))
    #expect(saved.iconShortName == .cleared)

    actions.setIcon(nil, of: id)
    await settle(store)
    saved = await reload()
    #expect(saved.icon == .cleared)
  }

  @Test func theLabelStaysUnsetWhenItIsEmptyAndNoneIsSaved() async {
    let (actions, store) = await start()
    actions.saveShortName("", of: id)
    await settle(store)
    #expect(await reload().iconShortName == .unset)
  }

  @Test func binaryPathsRoundTripPerCluster() async {
    let (actions, store) = await start()
    #expect(actions.commitBinaryPath("  /opt/bin/kubectl ", binary: .kubectl, of: id) == "/opt/bin/kubectl")
    #expect(actions.commitBinaryPath("/opt/bin/helm", binary: .helm, of: id) == "/opt/bin/helm")
    await settle(store)
    var saved = await reload()
    #expect(saved.kubectlPath == "/opt/bin/kubectl")
    #expect(saved.helmPath == "/opt/bin/helm")

    #expect(actions.commitBinaryPath("~", binary: .helm, of: id) == NSHomeDirectory())
    #expect(actions.commitBinaryPath("  ", binary: .kubectl, of: id) == "")
    await settle(store)
    saved = await reload()
    #expect(saved.kubectlPath == nil)
    #expect(saved.helmPath == NSHomeDirectory())

    // The other cluster keeps nothing.
    let (_, again) = await start()
    #expect(again.model.preferences(of: "cluster-2")?.kubectlPath == nil)
  }

  @Test func theBinaryFieldReportsAMissingFile() async {
    let (actions, _) = await start(pathKinds: ["/there": .kind("file"), "/gone": .kind("missing")])
    #expect(await actions.binaryPathError("/there") == nil)
    #expect(await actions.binaryPathError("/gone") == "\"/gone\" is not a valid file path")
    #expect(await actions.binaryPathError("") == nil)
  }

  @Test func proxyRoundTrips() async {
    let (actions, store) = await start()
    actions.saveProxy("socks5://127.0.0.1:1080", of: id)
    await settle(store)
    #expect(await reload().httpsProxy == "socks5://127.0.0.1:1080")
  }

  @Test func terminalSettingsRoundTrip() async {
    let (actions, store) = await start(pathKinds: ["/tmp": .kind("directory"), "/etc/hosts": .kind("file")])
    #expect(await actions.commitWorkingDirectory("/tmp", of: id) == .saved("/tmp"))
    actions.saveDefaultNamespace("kube-system", of: id)
    await settle(store)
    var saved = await reload()
    #expect(saved.terminalCWD == "/tmp")
    #expect(saved.defaultNamespace == "kube-system")

    // A file is refused, nothing changes, and the user sees why.
    #expect(await actions.commitWorkingDirectory("/etc/hosts", of: id) == .refused)
    #expect(notifications.notifications.last?.message.description.contains("is a file and not a directory") == true)
    await settle(store)
    #expect(await reload().terminalCWD == "/tmp")

    #expect(await actions.commitWorkingDirectory("", of: id) == .cleared)
    actions.saveDefaultNamespace("", of: id)
    await settle(store)
    saved = await reload()
    #expect(saved.terminalCWD == nil)
    #expect(saved.defaultNamespace == nil)
  }

  @Test func namespaceSettingsRoundTrip() async {
    let (actions, store) = await start()
    actions.addAccessibleNamespaces("team-a,team-b", of: id)
    actions.addAccessibleNamespaces("team-a,team-c", of: id)
    actions.addAccessibleNamespaces("Not Valid", of: id)
    actions.setSkipNamespaceAuthorizationCheck(true, of: id)
    await settle(store)
    var (_, again) = await start()
    #expect(again.model.accessibleNamespaces(of: id) == ["team-a", "team-b", "team-c"])
    #expect(again.model.preferences(of: id)?.skipNamespaceAuthorizationCheck == true)

    actions.removeAccessibleNamespace("team-b", of: id)
    actions.setSkipNamespaceAuthorizationCheck(false, of: id)
    await settle(store)
    (_, again) = await start()
    #expect(again.model.accessibleNamespaces(of: id) == ["team-a", "team-c"])
    #expect(again.model.preferences(of: id)?.skipNamespaceAuthorizationCheck == false)
  }

  @Test func nodeShellSettingsRoundTrip() async {
    let (actions, store) = await start()
    actions.saveNodeShell(
      NodeShellValues(
        nodeShellImage: "alpine:3", nodeShellWindowsImage: "ps:7", imagePullSecret: "regcred",
        debugContainerImage: "busybox"), of: id)
    await settle(store)
    var saved = await reload()
    #expect(NodeShellValues(saved: saved).nodeShellImage == "alpine:3")
    #expect(saved.nodeShellWindowsImage == "ps:7")
    #expect(saved.imagePullSecret == "regcred")
    #expect(saved.debugContainerImage == "busybox")

    actions.saveNodeShell(NodeShellValues(nodeShellImage: "alpine:3"), of: id)
    await settle(store)
    saved = await reload()
    #expect(saved.nodeShellImage == "alpine:3")
    #expect(saved.nodeShellWindowsImage == nil)
    #expect(saved.imagePullSecret == nil)
    #expect(saved.debugContainerImage == nil)
  }

  @Test func metricsSettingsRoundTrip() async {
    let (actions, store) = await start()
    actions.saveProvider("helm", of: id)
    var form = PrometheusFormValues()
    form.path = "monitoring/prometheus-server:80"
    form.customPrefix = "prometheus"
    form.useHttps = true
    actions.savePrometheus(form, providerType: "helm", of: id)
    actions.saveRequestMethod("GET", of: id)
    actions.saveFilesystemMountpoints("/|/data", of: id)
    actions.setHiddenMetrics(["Pod", "Node"], of: id)
    await settle(store)
    var saved = await reload()
    #expect(saved.prometheusProviderType == "helm")
    #expect(
      saved.prometheus
        == PrometheusAddress(
          namespace: "monitoring", service: "prometheus-server", port: 80, prefix: "/prometheus", https: true))
    #expect(saved.prometheusRequestMethod == "GET")
    #expect(saved.filesystemMountpoints == "/|/data")
    #expect(saved.hiddenMetrics == ["Pod", "Node"])

    actions.saveProvider(nil, of: id)
    actions.savePrometheus(PrometheusFormValues(), providerType: nil, of: id)
    actions.hideAllMetrics(of: id)
    await settle(store)
    saved = await reload()
    #expect(saved.prometheusProviderType == nil)
    #expect(saved.prometheus == nil)
    // The Electron app saves the names of the enum cases here.
    #expect(saved.hiddenMetrics?.contains("VolumeClaim") == true)
    #expect(saved.hiddenMetrics?.count == 12)

    actions.showAllMetrics(of: id)
    await settle(store)
    #expect(await reload().hiddenMetrics == [])
  }

  @Test func aChangeKeepsWhatTheAppDoesNotKnow() async throws {
    let (actions, store) = await start()
    actions.saveProxy("http://p:1", of: id)
    actions.addAccessibleNamespaces("x", of: id)
    await settle(store)
    let file = try JSONValue.parse(Data(contentsOf: directory.appending(path: "lens-cluster-store.json")))
    #expect(file["__internal__"]?["migrations"]?["version"] == "1.0.0")
    let cluster = try #require(
      { if case .array(let items)? = file["clusters"] { items.first } else { nil } }())
    #expect(cluster["metadata"]?["version"] == "v1.30.0")
    #expect(cluster["labels"]?["env"] == "dev")
    #expect(cluster["preferences"]?["somethingNew"]?["keep"] == true)
    #expect(cluster["preferences"]?["clusterName"] == "Kind")
    #expect(cluster["preferences"]?["httpsProxy"] == "http://p:1")
  }

  @Test func changesReachTheFileInTheOrderTheyWereMade() async {
    let (actions, store) = await start()
    for index in 0..<20 { actions.saveProxy("http://p:\(index)", of: id) }
    await settle(store)
    #expect(await reload().httpsProxy == "http://p:19")
  }
}
