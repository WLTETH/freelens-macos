/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import KubeKit
import SidecarClient
import Synchronization
import Testing

@testable import AppFeatures

/// A cluster API that answers each request with `answer`, and records the requests.
private final class Server: KubeTransport {
  private let recorded = Mutex<[KubeRequest]>([])
  private let answer: @Sendable (KubeRequest) -> String

  init(_ answer: @escaping @Sendable (KubeRequest) -> String) { self.answer = answer }

  var requests: [KubeRequest] { recorded.withLock { $0 } }

  func send(_ request: KubeRequest) async throws -> KubeResponse {
    recorded.withLock { $0.append(request) }
    return KubeResponse(status: 200, body: Data(answer(request).utf8))
  }

  func stream(_ request: KubeRequest) async throws -> KubeStreamResponse {
    throw KubeError.invalidResponse("no watch")
  }

  @MainActor var resources: RawResources {
    let client = KubeClient(transport: self)
    return RawResources { client }
  }
}

private func ordered(_ json: String) throws -> KubeOrderedValue {
  try OrderedJSON.parse(Data(json.utf8))
}

@MainActor
@Suite struct EditorTests {
  @Test("YAML reads as js-yaml reads it, and dumps back the same")
  func yaml() throws {
    let document = """
      a: yes
      b: true
      c: 007
      d: 2026-01-01
      e: "12"
      f: |
        x
        y
      g: [1, 2.5, -0x1A, 0o17, null, ~, .5, 1e3]
      h: {}
      "10": ten
      "2": two
      i: !!str 5
      base: &b {k: v}
      ref: *b
      <<: *b
      j:
      k: '&x'
      """
    let value = try YAMLCodec.load(document)
    #expect(
      value.json
        == #"{"2":"two","10":"ten","a":"yes","b":true,"c":7,"d":"2026-01-01","e":"12","f":"x\ny\n","g":[1,2.5,"-0x1A",15,null,null,0.5,1000],"h":{},"i":"5","base":{"k":"v"},"ref":{"k":"v"},"<<":{"k":"v"},"j":null,"k":"&x"}"#
    )
    #expect(try YAMLCodec.load(KubeYAML.dump(ordered: value)) == value)
    #expect(KubeYAML.dump(ordered: try ordered(#"{"b":1,"a":["yes"]}"#)) == "b: 1\na:\n- \"yes\"\n")
  }

  @Test func yamlErrorsNameTheLine() throws {
    #expect(throws: YAMLError.self) { try YAMLCodec.loadAll("a: 1\na: 2\n") }
    do {
      _ = try YAMLCodec.loadAll("a: 1\n  b: 2\n")
      Issue.record("no error")
    } catch {
      #expect(error.line == 2)
    }
    #expect(try YAMLCodec.loadAll("a: 1\n---\n---\nb: 2\n").count == 3)
  }

  @Test func yamlEdgesFollowJsYaml() throws {
    #expect(try YAMLCodec.load("a: |\n  x").json == #"{"a":"x\n"}"#)
    #expect(try YAMLCodec.loadAll("a: 1\n...\nb: 2\n").map(\.json) == [#"{"a":1}"#, #"{"b":2}"#])
    #expect(try YAMLCodec.load("a: 1\n...\n# end\n").json == #"{"a":1}"#)
    #expect(try YAMLCodec.loadAll("a: 1\n...\n---\nb: 2").count == 2)
    #expect(try YAMLCodec.load("[!!str 5, !!int 0x10, !!float 1, !!bool TRUE, !!null '', ! 7]").json == #"["5",16,1,true,null,"7"]"#)
    #expect(try YAMLCodec.load("!!map {a: !!seq []}").json == #"{"a":[]}"#)
    for refused in ["a: !foo 1", "a: !!binary aGk=", "a: !!int x", "a: !!int 1.5", "a: !!bool yes", "a: !x []", "!x {}"] {
      #expect(throws: YAMLError.self, "\(refused)") { try YAMLCodec.load(refused) }
    }
  }

  @Test("The patch is the one of rfc6902", arguments: [
    (
      #"{"a":1,"b":{"c":[1,2,3]},"d":"x"}"#, #"{"b":{"c":[1,3,4,5]},"d":"y","e":null}"#,
      #"[{"op":"remove","path":"/a"},{"op":"add","path":"/e","value":null},{"op":"remove","path":"/b/c/1"},{"op":"add","path":"/b/c/-","value":4},{"op":"add","path":"/b/c/-","value":5},{"op":"replace","path":"/d","value":"y"}]"#
    ),
    (
      #"{"l":[{"n":"a","v":1},{"n":"b","v":2},{"n":"c"}]}"#, #"{"l":[{"n":"b","v":2},{"n":"c","v":9},{"n":"d"}]}"#,
      #"[{"op":"remove","path":"/l/0"},{"op":"add","path":"/l/1/v","value":9},{"op":"add","path":"/l/-","value":{"n":"d"}}]"#
    ),
    (
      #"{"l":[1,2,3,4,5]}"#, #"{"l":[0,1,2,5,6,7]}"#,
      #"[{"op":"add","path":"/l/0","value":0},{"op":"replace","path":"/l/3","value":5},{"op":"replace","path":"/l/4","value":6},{"op":"replace","path":"/l/5","value":7}]"#
    ),
    (#"{"l":[]}"#, #"{"l":[1,2]}"#, #"[{"op":"add","path":"/l/-","value":1},{"op":"add","path":"/l/-","value":2}]"#),
    (
      #"{"a/b":{"c~d":1},"l":[[1],[2]]}"#, #"{"a/b":{"c~d":2},"l":[[2]]}"#,
      #"[{"op":"replace","path":"/a~1b/c~0d","value":2},{"op":"remove","path":"/l/0"}]"#
    ),
    (#"{"l":["a","b","c"]}"#, #"{"l":["c","b","a"]}"#, #"[{"op":"replace","path":"/l/0","value":"c"},{"op":"replace","path":"/l/2","value":"a"}]"#),
    (#"{"x":[1,2]}"#, #"{"x":{"y":1}}"#, #"[{"op":"replace","path":"/x","value":{"y":1}}]"#),
  ])
  func patch(before: String, after: String, expected: String) throws {
    let operations = JSONPatch.diff(try ordered(before), try ordered(after))
    #expect(KubeOrderedValue.array(operations.map(\.ordered)).json == expected)
  }

  private func pod(image: String, cpu: String) -> String {
    #"{"apiVersion":"v1","kind":"Pod","metadata":{"name":"p","selfLink":"/api/v1/namespaces/d/pods/p"},"spec":{"containers":[{"name":"main","image":"\#(image)","resources":{"requests":{"cpu":"\#(cpu)"}}}]}}"#
  }

  @Test func resourceChangesOfAPodGoToTheResizeSubresource() throws {
    let first = try ordered(pod(image: "a", cpu: "1"))
    let resize = try ResourcePatch.make(current: try ordered(pod(image: "a", cpu: "2")), first: first)
    #expect(resize.path == "/api/v1/namespaces/d/pods/p/resize")
    #expect(resize.strategy == .strategic)
    #expect(resize.body == #"{"spec":{"containers":[{"name":"main","resources":{"requests":{"cpu":"2"}}}]}}"#)
    #expect(throws: EditorFailure.self) {
      try ResourcePatch.make(current: try ordered(pod(image: "b", cpu: "2")), first: first)
    }
    let image = try ResourcePatch.make(current: try ordered(pod(image: "b", cpu: "1")), first: first)
    #expect(image.strategy == .json)
    #expect(
      image.body
        == #"[{"op":"add","path":"/metadata/annotations","value":{"freelens.app/resource-version":"v1"}},{"op":"replace","path":"/spec/containers/0/image","value":"b"}]"#
    )
  }

  nonisolated private static let widget =
    #"{"apiVersion":"x.io/v1","kind":"Widget","metadata":{"name":"w","namespace":"d","managedFields":[{"manager":"m"}]},"spec":{"size":1,"unknown":{"deep":[true]}}}"#

  @Test func anEditKeepsTheDraftAndSendsOnlyWhatChanged() async throws {
    let server = Server { _ in Self.widget }
    let link = "/apis/x.io/v1/namespaces/d/widgets/w"
    let model = EditResourceModel(selfLink: link, draft: nil, resources: server.resources)
    var drafts: [String?] = []
    model.onDraft = { drafts.append($0) }
    await model.load()
    #expect(model.state == .loaded)
    #expect(model.text.hasPrefix("apiVersion: x.io/v1\nkind: Widget\nmetadata:\n  name: w\n"))
    #expect(!model.text.contains("managedFields"))
    model.edit(model.text.replacingOccurrences(of: "size: 1", with: "size: 2"))
    let typed = model.text
    #expect(drafts.last == typed)
    // The tab shows again, or the object changes in the cluster: nothing is read again.
    await model.load()
    #expect(model.text == typed)
    #expect(server.requests.count == 1)

    model.edit("spec: [")
    #expect(!model.canSave && model.errorLine != nil)
    model.edit(typed)
    let saved = try await model.save()
    #expect(saved.name == "w")
    let request = try #require(server.requests.last)
    #expect(request.method == "PATCH")
    #expect(request.path == "/api-kube" + link)
    #expect(request.headers["Content-Type"] == "application/json-patch+json")
    #expect(
      String(decoding: request.body ?? Data(), as: UTF8.self)
        == #"[{"op":"add","path":"/metadata/annotations","value":{"freelens.app/resource-version":"v1"}},{"op":"replace","path":"/spec/size","value":2}]"#
    )
    #expect(drafts.last == .some(nil))
  }

  nonisolated private static let deployment =
    #"{"apiVersion":"apps/v1","kind":"Deployment","metadata":{"name":"web","namespace":"d","annotations":{"freelens.app/resource-version":"v1"}},"spec":{"replicas":1,"template":{"spec":{"containers":[{"name":"a","image":"a:1"},{"name":"b","image":"b:1"}]}}}}"#

  private func edited() async -> (Server, EditResourceModel) {
    let server = Server { _ in Self.deployment }
    let model = EditResourceModel(
      selfLink: "/apis/apps/v1/namespaces/d/deployments/web", draft: nil, resources: server.resources)
    await model.load()
    return (server, model)
  }

  @Test func sortRespectsManagedFieldsVisibility() async throws {
    let server = Server { _ in Self.widget }
    let model = EditResourceModel(
      selfLink: "/apis/x.io/v1/namespaces/d/widgets/w", draft: nil, resources: server.resources)
    await model.load()
    model.setSortKeys(true)
    model.setShowsManagedFields(true)
    model.setSortKeys(false)
    #expect(model.text.contains("managedFields"))
    model.setSortKeys(true)
    model.setShowsManagedFields(false)
    model.setSortKeys(false)
    #expect(!model.text.contains("managedFields"))
  }

  @Test func sortShowsTheSavedObjectAfterASave() async throws {
    let (_, model) = await edited()
    model.setSortKeys(true)
    model.edit(model.text.replacingOccurrences(of: "replicas: 1", with: "replicas: 3"))
    _ = try await model.save()
    model.setSortKeys(false)
    #expect(model.text.contains("replicas: 3"))
    #expect(!model.text.contains("replicas: 1"))
  }

  @Test func aListEditAfterASaveChangesTheRightItem() async throws {
    let (server, model) = await edited()
    model.setSortKeys(true)
    model.edit(model.text.replacingOccurrences(of: "      - image: a:1\n        name: a\n", with: ""))
    #expect(!model.text.contains("a:1"))
    _ = try await model.save()
    model.setSortKeys(false)
    #expect(!model.text.contains("a:1"))
    model.edit(model.text.replacingOccurrences(of: "b:1", with: "b:2"))
    _ = try await model.save()
    let body = String(decoding: server.requests.last?.body ?? Data(), as: UTF8.self)
    #expect(body == #"[{"op":"replace","path":"/spec/template/spec/containers/0/image","value":"b:2"}]"#)
  }

  @Test func aDraftOfAnEarlierRunIsKept() async throws {
    let server = Server { _ in Self.widget }
    let model = EditResourceModel(
      selfLink: "/apis/x.io/v1/namespaces/d/widgets/w", draft: "kind: Mine\n", resources: server.resources)
    #expect(model.text == "kind: Mine\n")
    await model.load()
    #expect(model.text == "kind: Mine\n")
  }

  @Test func createSendsEveryObjectToMain() async throws {
    let server = Server { _ in
      #"{"callWasSuccessful":true,"response":"{\"kind\":\"ConfigMap\",\"apiVersion\":\"v1\",\"metadata\":{\"name\":\"a\"}}"}"#
    }
    let model = CreateResourceModel(resources: server.resources)
    model.edit("kind: ConfigMap\n---\n---\nkind: Secret\n")
    var created: [String] = []
    let done = await model.create(created: { created.append($0.name) }, failed: { Issue.record("\($0)") })
    #expect(done && created == ["a", "a"])
    #expect(server.requests.map(\.path) == ["/api/stack", "/api/stack"])
    #expect(
      Set(server.requests.map { String(decoding: $0.body ?? Data(), as: UTF8.self) })
        == [#""kind: ConfigMap\n""#, #""kind: Secret\n""#])
  }

  @Test func theBuiltInTemplatesAreThoseOfElectron() throws {
    var root = URL(filePath: #filePath)
    for _ in 0..<7 { root.deleteLastPathComponent() }
    let folder = root.appending(path: "packages/resource-templates/templates/create-resource")
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    #expect(TemplateGroup.builtIn.options.count == files.count)
    for file in files {
      let template = TemplateGroup.builtIn.options.first { $0.label == file.deletingPathExtension().lastPathComponent }
      #expect(template?.value == (try String(contentsOf: file, encoding: .utf8)))
    }
  }

  @Test func theMinimapFollowsThePreferencesAndScrollsTheEditor() {
    let surface = YAMLEditorSurface()
    let minimap = surface.view.minimap
    func apply(_ stored: JSONValue?) {
      surface.apply(EditorConfiguration(stored: stored))
      surface.view.layoutSubtreeIfNeeded()
    }
    surface.view.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
    apply(nil)
    surface.show((0..<2000).map { "key\($0): value" }.joined(separator: "\n"))
    #expect(!minimap.isHidden && minimap.frame.minX == 520 && surface.scroll.frame.maxX == 520)
    #expect(!minimap.isAccessibilityElement() && minimap.isAccessibilityHidden())
    #expect(minimap.lineCount == 2000)
    #expect(minimap.visibleLines.first == 0 && minimap.slider.minY == 0)

    minimap.press(at: 200)
    let clicked = minimap.visibleLines.first
    #expect(clicked > 50 && clicked < 150)
    minimap.drag(to: 260)
    #expect(minimap.visibleLines.first > clicked + 100)
    minimap.drag(to: 10_000)
    #expect(minimap.visibleLines.first + minimap.visibleLines.count >= 1999)
    #expect(minimap.slider.maxY <= 302)

    apply(.object(["minimap": .object(["side": "left"])]))
    #expect(minimap.frame.minX == 0 && surface.scroll.frame.minX == 80)
    apply(.object(["minimap": .object(["enabled": .bool(false)])]))
    #expect(minimap.isHidden && surface.scroll.frame.width == 600)
  }

  @Test func theEditorShowsTheUndoneText() {
    let surface = YAMLEditorSurface()
    var changes: [String] = []
    surface.onChange = { changes.append($0) }
    surface.show("loaded: true\n")
    #expect(surface.textView.undoManager?.canUndo == false)
    surface.show("kind: Pod\n")
    surface.textView.undoManager?.undo()
    #expect(surface.textView.string == "loaded: true\n")
    #expect(changes.last == "loaded: true\n")
  }
}

/// The local storage file of a cluster, behind a sidecar that can be down.
private final class RestartingStorage: ShellMessaging {
  private let file = Mutex<(isDown: Bool, state: [String: JSONValue])>((true, [:]))

  var state: [String: JSONValue] { file.withLock { $0.state } }
  func start() { file.withLock { $0.isDown = false } }

  func request(_ channel: String, payload: JSONValue) async throws -> JSONValue {
    try file.withLock { file in
      if file.isDown { throw KubeError.invalidResponse("restarting") }
      if channel == "write-frame-local-storage", case .object(let state)? = payload["state"] { file.state = state }
      return ["callWasSuccessful": true, "response": .object(file.state)]
    }
  }

  func send(message channel: String, payload: JSONValue) async throws {}

  func messages(on channel: String) async throws -> AsyncThrowingStream<JSONValue, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

@MainActor
@Suite struct DockTabDataTests {
  @Test func aWriteDuringARestartRunsAgainAndTheWaitForItIsBounded() async {
    let storage = RestartingStorage()
    let data = DockTabData(
      key: "create_resource", storage: FrameStorage(clusterId: "c-restart") { storage }, retry: .milliseconds(20))
    data.set("t1", "kind: Pod")
    let started = ContinuousClock.now
    await DockTabData.flush([data], within: .milliseconds(100))
    #expect(ContinuousClock.now - started < .seconds(1))
    #expect(storage.state.isEmpty)
    storage.start()
    await DockTabData.flush([data], within: .seconds(5))
    #expect(storage.state["create_resource"] == .object(["t1": "kind: Pod"]))
  }
}

@MainActor
@Suite struct CreateFailureTests {
  @Test func aFailureShowsItsOwnTextAsElectronDoes() {
    let notifications = NotificationStore()
    CreateResourceView.showFailure("namespaces \"x\" not found", in: notifications)
    CreateResourceView.showFailure("", in: notifications)
    #expect(notifications.notifications.map(\.title) == [nil, nil])
    #expect(
      notifications.notifications.map { String($0.message.characters) }
        == ["namespaces \"x\" not found", "Unknown error occurred while creating resources"])
  }
}
