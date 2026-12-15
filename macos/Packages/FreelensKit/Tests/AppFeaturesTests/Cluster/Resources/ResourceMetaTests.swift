/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit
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
}
