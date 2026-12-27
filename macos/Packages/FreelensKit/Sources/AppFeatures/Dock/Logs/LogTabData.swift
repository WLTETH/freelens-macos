/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
import SidecarClient

/// What a logs tab keeps in `pod_logs` (`LogTabData`).
struct LogTabData: Equatable {
  struct Owner: Equatable {
    var uid: String
    var name: String
    var kind: String
  }

  var owner: Owner?
  var selectedPodId: String
  /// The tab of a workload, which shows all its pods.
  var combined = false
  var podSelector: [String] = []
  var namespace: String
  var selectedContainer: String
  var showTimestamps = false
  var showPrevious = false
  var showWordWrap = true

  init(owner: Owner?, selectedPodId: String, namespace: String, selectedContainer: String) {
    self.owner = owner
    self.selectedPodId = selectedPodId
    self.namespace = namespace
    self.selectedContainer = selectedContainer
  }

  /// `nil` for data the validator of the Electron app refuses.
  init?(stored: JSONValue) {
    guard let pod = stored["selectedPodId"]?.stringValue, !pod.isEmpty,
      let namespace = stored["namespace"]?.stringValue,
      case .bool(let timestamps)? = stored["showTimestamps"], case .bool(let previous)? = stored["showPrevious"],
      case .bool(let wrap)? = stored["showWordWrap"]
    else { return nil }
    var owner: Owner?
    if let value = stored["owner"] {
      guard let uid = value["uid"]?.stringValue, let name = value["name"]?.stringValue,
        let kind = value["kind"]?.stringValue
      else { return nil }
      owner = Owner(uid: uid, name: name, kind: kind)
    }
    self.init(
      owner: owner, selectedPodId: pod, namespace: namespace,
      selectedContainer: stored["selectedContainer"]?.stringValue ?? "")
    showTimestamps = timestamps
    showPrevious = previous
    showWordWrap = wrap
    combined = stored["combined"] == .bool(true)
    if case .array(let labels)? = stored["podSelector"] { podSelector = labels.compactMap(\.stringValue) }
  }

  var stored: JSONValue {
    var members: [String: JSONValue] = [
      "selectedPodId": .string(selectedPodId), "namespace": .string(namespace),
      "selectedContainer": .string(selectedContainer), "showTimestamps": .bool(showTimestamps),
      "showPrevious": .bool(showPrevious), "showWordWrap": .bool(showWordWrap),
    ]
    if let owner {
      members["owner"] = .object([
        "uid": .string(owner.uid), "name": .string(owner.name), "kind": .string(owner.kind),
      ])
    }
    if combined { members["combined"] = .bool(true) }
    if !podSelector.isEmpty { members["podSelector"] = .array(podSelector.map(JSONValue.string)) }
    return .object(members)
  }

  /// The container `kubectl` picks: the one the annotation names, else the first.
  static func defaultContainer(of pod: Pod) -> String? {
    let containers = pod.allContainers
    if let name = pod.metadata.annotations?["kubectl.kubernetes.io/default-container"],
      containers.contains(where: { $0.name == name })
    {
      return name
    }
    return containers.first?.name
  }
}
