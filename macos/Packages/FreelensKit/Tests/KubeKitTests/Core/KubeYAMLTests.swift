/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

/// The expected texts are the output of js-yaml 5.5.1 `dump` with `defaultYamlDumpOptions`.
@Suite struct KubeYAMLTests {
  private func dump(_ json: String) throws -> String {
    try #require(KubeYAML.dump(json: json))
  }

  @Test func writesAManifestWithSortedKeysAndQuotedStrings() throws {
    let json = """
      {"apiVersion":"v1","kind":"ConfigMap","metadata":{"annotations":{},"name":"demo","namespace":"default"},
      "data":{"key":"value","multi":"line one\\nline two","num":"42","empty":"","yes":"true","colon":"a: b","list":"- x"}}
      """
    #expect(
      try dump(json) == """
        apiVersion: v1
        data:
          colon: "a: b"
          empty: ""
          key: value
          list: "- x"
          multi: |-
            line one
            line two
          num: "42"
          "yes": "true"
        kind: ConfigMap
        metadata:
          annotations: {}
          name: demo
          namespace: default

        """)
  }

  @Test func writesManagedFieldsKeysPlain() throws {
    let json = """
      {"f:metadata":{"f:labels":{".":{},"f:app":{}}},"f:spec":{"f:containers":{"k:{\\"name\\":\\"nginx\\"}":{".":{},"f:image":{}}}}}
      """
    #expect(
      try dump(json) == """
        f:metadata:
          f:labels:
            .: {}
            f:app: {}
        f:spec:
          f:containers:
            k:{"name":"nginx"}:
              .: {}
              f:image: {}

        """)
  }

  @Test func writesSequencesWithoutIndent() throws {
    let json = #"{"a":[1,2,{"b":null,"c":true,"d":1.5}],"e":[],"f":[[1,2],["x"]]}"#
    #expect(
      try dump(json) == """
        a:
        - 1
        - 2
        - b: null
          c: true
          d: 1.5
        e: []
        f:
        - - 1
          - 2
        - - x

        """)
  }

  @Test func quotesStringsThatReadBackAsAnotherType() throws {
    let json = """
      {"g":"#hash","h":" lead","i":"tab\\there","j":"~","k":"null","l":"0x1F","m":"1e3","n":"été","r":"@at",
      "u":"a #b","v":"key:","x":"\\"dq\\"","y":"%p","t":"2001-12-14","s":"1:30","w":"<<","z":"="}
      """
    #expect(
      try dump(json) == """
        g: "#hash"
        h: " lead"
        i: "tab\\there"
        j: "~"
        k: "null"
        l: "0x1F"
        m: "1e3"
        "n": été
        r: "@at"
        s: "1:30"
        t: "2001-12-14"
        u: "a #b"
        v: "key:"
        w: "<<"
        x: "\\"dq\\""
        "y": "%p"
        z: "="

        """)
  }

  @Test func foldsLongLines() throws {
    let long = String(repeating: "x", count: 100) + " " + String(repeating: "y", count: 10)
    #expect(try dump(#"{"o":"\#(long)"}"#) == "o: >-\n  \(String(repeating: "x", count: 100))\n  yyyyyyyyyy\n")
  }

  @Test func keepsTrailingLineBreaks() throws {
    #expect(try dump(#"{"x":"a\n\n"}"#) == "x: |+\n  a\n\n...\n")
  }

  @Test func writesScalarsAtTheRoot() throws {
    #expect(try dump(#""text""#) == "text\n")
    #expect(try dump(#"" a\nb""#) == "\" a\\nb\"\n")
    #expect(try dump("{}") == "{}\n")
    #expect(try dump("-0") == "-0.0\n")
  }

  @Test func writesNumbersAsJavaScriptDoes() {
    #expect(JSNumber.yaml(1e21) == "1.e+21")
    #expect(JSNumber.yaml(1.5e21) == "1.5e+21")
    #expect(JSNumber.yaml(1e-7) == "1.e-7")
    #expect(JSNumber.yaml(0.000001) == "0.000001")
    #expect(JSNumber.yaml(123_456_789_012_345_680_000) == "123456789012345680000")
    #expect(JSNumber.yaml(100) == "100")
    #expect(JSNumber.yaml(0.1) == "0.1")
    #expect(JSNumber.yaml(-3.5) == "-3.5")
  }

  @Test func returnsNilForTextThatIsNotJSON() {
    #expect(KubeYAML.dump(json: "{not json") == nil)
  }
}
