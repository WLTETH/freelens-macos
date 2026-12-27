/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@MainActor
struct PodDebugDialogTests {
  private static func pod(
    metadata: String = "", spec: String = #""nodeName":"n1","#, phase: String = "Running"
  ) throws -> Pod {
    let json =
      #"{"apiVersion":"v1","kind":"Pod","metadata":{"name":"app","namespace":"default","uid":"pod-uid"\#(metadata)},"spec":{\#(spec)"containers":[{"name":"app","image":"app"},{"name":"sidecar","image":"s"}]},"status":{"phase":"\#(phase)"}}"#
    return try JSONDecoder().decode(Pod.self, from: Data(json.utf8))
  }

  private static let expected = DebugContainerSpec(
    namespace: "default", pod: "app", podUid: "pod-uid", container: "freelens-debug-123", image: "alpine:latest",
    target: "app", profile: "general")

  private func model(_ pod: Pod) -> PodDebugDialogModel {
    PodDebugDialogModel(pod: pod, image: "alpine:latest", id: "123")
  }

  @Test func theDefaultsOfTheDialog() throws {
    #expect(try model(Self.pod()).result.get() == Self.expected)
    #expect(PodDebugDialogModel.randomId().wholeMatch(of: /[0-9a-f]{8}/) != nil)
    let annotated = try Self.pod(metadata: #","annotations":{"kubectl.kubernetes.io/default-container":"sidecar"}"#)
    #expect(model(annotated).target == "sidecar")
  }

  @Test func theRequestCarriesWhatTheDialogDescribes() throws {
    let dialog = try model(Self.pod())
    dialog.profile = "netadmin"
    dialog.env = "A: 1\nB: x=y z\nC:\nD: true\nE: [a, {f: 0x10}]\nF: '1.50'\n"
    dialog.custom = "securityContext:\n  runAsUser: 0\n"
    let spec = try dialog.result.get()
    #expect(spec.env == ["A=1", "B=x=y z", "C=", "D=true", #"E=["a",{"f":16}]"#, "F=1.50"])
    #expect(spec.custom == dialog.custom)

    let items = TerminalQuery.items(tabId: "t", stored: ["debugContainer": spec.stored])
    #expect(items.map { "\($0.0)=\($0.1)" }.prefix(9) == [
      "id=t", "type=debug-container", "namespace=default", "pod=app", "podUid=pod-uid",
      "container=freelens-debug-123", "image=alpine:latest", "target=app", "profile=netadmin",
    ])
    #expect(items.filter { $0.0 == "env" }.map(\.1) == spec.env)
    #expect(items.last?.0 == "custom")

    dialog.profile = ""
    #expect(try dialog.result.get().profile == nil)
  }

  @Test(arguments: [
    ("", nil, nil, "Enter an image reference without spaces."),
    ("alpine latest", nil, nil, "Enter an image reference without spaces."),
    ("--help", nil, nil, "Enter an image reference without spaces."),
    (nil, "- A=1", nil, "The environment must be a mapping."),
    (nil, "a: 1\n---\nb: 2", nil, "The environment must be a single document."),
    (nil, "A B: 1", nil, "Invalid environment variable: A B=1"),
    (nil, nil, "sleep", "The custom container spec must be a mapping."),
    (nil, "A: [", nil, "The environment is not valid YAML"),
  ] as [(String?, String?, String?, String)])
  func invalidFieldsDoNotStart(image: String?, env: String?, custom: String?, error: String) throws {
    let dialog = try model(Self.pod())
    if let image { dialog.image = image }
    if let env { dialog.env = env }
    if let custom { dialog.custom = custom }
    guard case .failure(let invalid) = dialog.result else {
      Issue.record("started")
      return
    }
    #expect(invalid.message.hasPrefix(error))
  }

  @Test func podsThatCannotBeDebugged() throws {
    #expect(PodDebug.unavailableReason(try Self.pod()) == nil)
    #expect(PodDebug.unavailableReason(try Self.pod(phase: "Failed")) == "This pod is terminating or has finished.")
    #expect(PodDebug.unavailableReason(try Self.pod(spec: "")) == "The pod must be scheduled on a node before debugging.")
    #expect(
      PodDebug.unavailableReason(try Self.pod(spec: #""nodeName":"n1","os":{"name":"windows"},"#))
        == "Debug containers currently support Linux pods only.")
    #expect(
      PodDebug.unavailableReason(try Self.pod(metadata: #","annotations":{"kubernetes.io/config.mirror":"x"}"#))
        == "Static pods do not support ephemeral containers.")
  }

  @Test func submittingStartsOnceAndCloses() throws {
    let dialogs = PodDebugDialogs()
    var started: [DebugContainerSpec] = []
    dialogs.show(try model(Self.pod())) { started.append($0) }
    dialogs.submit()
    dialogs.submit()
    #expect(started == [Self.expected])
    #expect(dialogs.model == nil)
  }
}
