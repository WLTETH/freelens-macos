/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import KubeKit

@Suite struct KubeMetadataTests {
  private func metadata(_ json: String) throws -> KubeMetadata {
    try JSONDecoder().decode(KubeMetadata.self, from: Data(json.utf8))
  }

  @Test func keepsTheEntriesOfManagedFieldsThatNameAManagerAndAnOperation() throws {
    let decoded = try metadata(
      """
      {"name":"x","managedFields":[
        {"manager":"kubectl","operation":"Update","apiVersion":"v1","time":"2026-01-02T03:04:05Z",
         "fieldsType":"FieldsV1","fieldsV1":{"f:data":{"f:a":{}}}},
        {"manager":"kubelet","operation":"Update","subresource":"status"},
        {"manager":"","operation":"Apply"},
        {"manager":"helm"},
        {"manager":3,"operation":"Update"}
      ]}
      """)

    #expect(decoded.managedFields?.count == 5)
    let entries = decoded.managedFieldsEntries
    #expect(entries.map(\.manager) == ["kubectl", "kubelet"])
    #expect(entries[0].apiVersion == "v1")
    #expect(entries[0].time == "2026-01-02T03:04:05Z")
    #expect(entries[0].fieldsV1 == .object(["f:data": .object(["f:a": .object([:])])]))
    #expect(entries[1].subresource == "status")
    #expect(entries[1].fieldsV1 == nil)
  }

  @Test func decodesAnObjectWhoseManagedFieldsHaveAnotherShape() throws {
    let decoded = try metadata(#"{"name":"x","managedFields":{"manager":"kubectl"}}"#)
    #expect(decoded.name == "x")
    #expect(decoded.managedFields == nil)
    #expect(decoded.managedFieldsEntries.isEmpty)
  }
}
