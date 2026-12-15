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
@Suite struct ResourceMetaTests {
  @Test func showsTheLastAppliedConfigurationAsYAML() {
    let applied =
      #"{"apiVersion":"v1","kind":"ConfigMap","metadata":{"annotations":{},"name":"demo"},"data":{"a":"1"}}"#
    #expect(
      ResourceMetaSection<KubeEvent>.lastAppliedYAML(applied) == """
        apiVersion: v1
        data:
          a: "1"
        kind: ConfigMap
        metadata:
          annotations: {}
          name: demo

        """)
  }

  @Test func showsALastAppliedConfigurationThatIsNotJSONAsItIs() {
    #expect(ResourceMetaSection<KubeEvent>.lastAppliedYAML("not: json") == "not: json")
  }

  @Test func labelsAManagedFieldsEntryWithItsManagerOperationAndSubresource() throws {
    let plain = try #require(
      KubeManagedFieldsEntry(.object(["manager": .string("kubectl"), "operation": .string("Apply")])))
    #expect(ResourceMetaSection<KubeEvent>.managedFieldsLabel(plain) == "kubectl: Apply")

    let status = try #require(
      KubeManagedFieldsEntry(
        .object(["manager": .string("kubelet"), "operation": .string("Update"), "subresource": .string("status")])))
    #expect(ResourceMetaSection<KubeEvent>.managedFieldsLabel(status) == "kubelet: Update (status)")

    let empty = try #require(
      KubeManagedFieldsEntry(
        .object(["manager": .string("kubelet"), "operation": .string("Update"), "subresource": .string("")])))
    #expect(ResourceMetaSection<KubeEvent>.managedFieldsLabel(empty) == "kubelet: Update")
  }

  @Test func showsTheFieldsOfAManagedFieldsEntryAsYAML() throws {
    let entry = try #require(
      KubeManagedFieldsEntry(
        .object([
          "manager": .string("kubectl"), "operation": .string("Update"),
          "fieldsV1": .object([
            "f:metadata": .object(["f:labels": .object([".": .object([:]), "f:app": .object([:])])])
          ]),
        ])))
    #expect(
      ResourceMetaSection<KubeEvent>.managedFieldsYAML(entry) == """
        f:metadata:
          f:labels:
            .: {}
            f:app: {}

        """)

    let withoutFields = try #require(
      KubeManagedFieldsEntry(.object(["manager": .string("kubectl"), "operation": .string("Update")])))
    #expect(ResourceMetaSection<KubeEvent>.managedFieldsYAML(withoutFields) == "")
  }

  @Test func showsAnUnknownTimeAsUnknown() {
    #expect(ResourceTimestampText.text(nil, now: .now) == "<unknown>")
    #expect(ResourceTimestampText.text("not a time", now: .now) == "<unknown>")
  }
}
