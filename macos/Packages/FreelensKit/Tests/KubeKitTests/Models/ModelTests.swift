/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct ModelTests {
  @Test func everyModelHasAFixture() {
    let kinds = ModelFixtures.types.map { $0.resource.kind }
    #expect(Set(kinds).count == kinds.count)
    #expect(Set(kinds) == Set(ModelFixtures.json.keys))
  }

  @Test func everyModelDecodesItsFixture() throws {
    func check<T: KubeModel>(_ type: T.Type) throws {
      let object = try decode(type, #require(ModelFixtures.json[T.resource.kind]))
      let resource = T.resource
      #expect(object.kind == resource.kind)
      #expect(object.apiVersion == (resource.group.isEmpty ? resource.version : "\(resource.group)/\(resource.version)"))
      #expect(object.name == "x")
      #expect(object.uid == "u-1")
      #expect(object.resourceVersion == "5")
      #expect(object.creationDate == Date(timeIntervalSince1970: 1_767_323_045))
      #expect(object.namespace == (resource.isNamespaced ? "ns" : nil))
    }
    for type in ModelFixtures.types { try check(type) }
  }

  @Test func everyModelKeepsItsKindAfterCompleting() throws {
    func check<T: KubeModel>(_ type: T.Type) throws {
      let resource = T.resource
      let link = resource.selfLink(name: "x", namespace: resource.isNamespaced ? "ns" : nil)

      // The item of a list: no kind, no apiVersion, no self link.
      let bare = try decode(type, #"{"metadata":{"name":"x","namespace":"ns"}}"#)
      #expect(bare.kind == nil)
      let completed = bare.completing(kind: resource.kind, apiVersion: "v9", selfLink: link)
      #expect(completed.kind == resource.kind)
      #expect(completed.apiVersion == "v9")
      #expect(completed.selfLink == link)

      // An object that has a kind keeps it when none is given; a self link it has stays.
      let full = try decode(type, #"{"kind":"Own","apiVersion":"own/v1","metadata":{"name":"x","selfLink":"/own"}}"#)
      let kept = full.completing(kind: nil, apiVersion: nil, selfLink: link)
      #expect(kept.kind == "Own")
      #expect(kept.apiVersion == "own/v1")
      #expect(kept.selfLink == "/own")

      // An empty self link is replaced.
      let empty = try decode(type, #"{"metadata":{"name":"x","selfLink":""}}"#)
      #expect(empty.completing(kind: nil, apiVersion: nil, selfLink: link).selfLink == link)
    }
    for type in ModelFixtures.types { try check(type) }
  }

  @Test func metadataHelpersMatchTheTypeScriptObject() throws {
    let pod = try decode(
      Pod.self,
      #"""
      {"metadata":{"name":"system:web","namespace":"ns","uid":"u","labels":{"b":"2","a":"1"},
      "annotations":{"kubectl.kubernetes.io/last-applied-configuration":"{}","note":"x"},"finalizers":["f"]}}
      """#)
    #expect(pod.scopedName == "ns/system:web")
    #expect(pod.labelStrings == ["a=1", "b=2"])
    #expect(pod.annotationStrings().count == 2)
    #expect(pod.annotationStrings(filter: true) == ["note=x"])
    #expect(pod.finalizers == ["f"])
    #expect(pod.searchFields == ["system:web", "ns", "u", "a=1", "b=2"])
    #expect(!pod.isNonSystem)
    #expect(pod.id == "u")
    #expect(try decode(Node.self, #"{"metadata":{"name":"n","selfLink":"/api/v1/nodes/n"}}"#).id == "/api/v1/nodes/n")
    #expect(try decode(Node.self, #"{"metadata":{"name":"n"}}"#).scopedName == "n")
  }

  @Test func kindsDeclareFixedVersionsUnlessTheTypeScriptChecks() {
    #expect(Pod.versionOptions == .fixed)
    #expect(Node.versionOptions == .fixed)
    #expect(!KubeVersionOptions.fixed.checkPreferredVersion)
  }

  @Test func convertsUnitsAsTheUtilitiesDo() {
    #expect(KubeQuantity.bytes("512Mi") == 536_870_912)
    #expect(KubeQuantity.bytes("1Gi") == 1_073_741_824)
    #expect(KubeQuantity.bytes("1.5Ki") == 1536)
    #expect(KubeQuantity.bytes("100") == 100)
    // The unanchored TypeScript pattern takes no decimal suffix: `129M` is 129.
    #expect(KubeQuantity.bytes("129M") == 129)
    #expect(KubeQuantity.bytes("abc") == nil)
    #expect(KubeQuantity.cpuCores("500m") == 0.5)
    #expect(KubeQuantity.cpuCores("4") == 4)
    #expect(KubeQuantity.cpuCores("100u") == 100 * 1e-6)
    #expect(KubeQuantity.cpuCores("1k") == 1000)
    #expect(KubeQuantity.cpuCores("1Ki") == nil)
    #expect(KubeQuantity.cpuCores("x") == nil)
  }
}
