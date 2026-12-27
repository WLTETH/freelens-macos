/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient
import Testing

@testable import AppFeatures

@Suite struct JSONPathTests {
  func value(_ path: String, _ json: String) throws -> JSONValue? {
    JSONPathQuery.value(path, in: try JSONValue.parse(Data(json.utf8)))
  }

  func text(_ path: String, _ json: String) throws -> String {
    JSONText.format(try value(path, json))
  }

  @Test func readsAKeyWithOrWithoutTheLeadingDollar() throws {
    #expect(try value(".bar", #"{"bar":false}"#) == .bool(false))
    #expect(try value("$.bar", #"{"bar":0}"#) == .number(0))
    #expect(try value("bar", #"{"bar":"x"}"#) == .string("x"))
    #expect(try value(".missing", #"{"bar":1}"#) == nil)
    #expect(try value(".bar.baz", #"{"bar":1}"#) == nil)
  }

  @Test func readsKeysWithDashesSlashesAndEscapedDots() throws {
    #expect(try value(".metadata.labels.alias-name", #"{"metadata":{"labels":{"alias-name":"a"}}}"#) == .string("a"))
    #expect(
      try value(".metadata.labels.kubesphere\\.io/alias-name", #"{"metadata":{"labels":{"kubesphere.io/alias-name":"b"}}}"#)
        == .string("b"))
    #expect(try value(".foo.hello\\.world", #"{"foo":{"hello.world":"bat"}}"#) == .string("bat"))
    #expect(try value(".metadata.labels['a.b']", #"{"metadata":{"labels":{"a.b":"c"}}}"#) == .string("c"))
    #expect(try value(".metadata.labels['serving\\.knative\\.dev/x']", #"{"metadata":{"labels":{"serving.knative.dev/x":"d"}}}"#) == .string("d"))
  }

  @Test func readsIndexesAndAnEmptyBracketAsTheFirstItem() throws {
    #expect(try value(".bar[1]", #"{"bar":["a","b"]}"#) == .string("b"))
    #expect(try value(".bar[-1]", #"{"bar":["a","b"]}"#) == .string("b"))
    #expect(try value(".bar[].foo", #"{"bar":[{"foo":1},{"foo":"hello"}]}"#) == .number(1))
    #expect(try value(".bar[5]", #"{"bar":["a"]}"#) == nil)
  }

  @Test func aWildcardOrASliceGivesEveryMatch() throws {
    #expect(try value(".bar[*].foo", #"{"bar":[{"foo":1},{"foo":"x"}]}"#) == .array([.number(1), .string("x")]))
    #expect(try value(".bar[0:2]", #"{"bar":["a","b","c"]}"#) == .array([.string("a"), .string("b")]))
    #expect(try value(".bar[-2:]", #"{"bar":["a","b","c"]}"#) == .array([.string("b"), .string("c")]))
    #expect(try value(".bar[::2]", #"{"bar":["a","b","c"]}"#) == .array([.string("a"), .string("c")]))
    #expect(try value(".bar[*]", #"{"bar":[]}"#) == .array([]))
    #expect(try value(".m.*", #"{"m":{"b":2,"a":1}}"#) == .array([.number(1), .number(2)]))
    // The keys that are array indices come first, ascending, as in `Object.keys`.
    #expect(
      try value(".m.*", #"{"m":{"b":"b","10":"ten","a":"a","2":"two"}}"#)
        == .array([.string("two"), .string("ten"), .string("a"), .string("b")]))
  }

  @Test func filtersByAComparison() throws {
    let conditions =
      #"{"status":{"conditions":[{"type":"Ready","status":"True"},{"type":"Synced","status":"False"}]}}"#
    #expect(try value(".status.conditions[?(@.type=='Ready')].status", conditions) == .string("True"))
    #expect(try value(".status.conditions[?(@.type==\"Synced\")].status", conditions) == .string("False"))
    #expect(try value(".status.conditions[?(@.type!='Ready')].type", conditions) == .string("Synced"))
    #expect(try value(".status.conditions[?(@.type=='Gone')].status", conditions) == nil)
    #expect(
      try value(".status.conditions[?(@.type=='Ready' && @.status=='True')].type", conditions) == .string("Ready"))
    #expect(
      try value(".status.conditions[?(@.type=='Nope' || @.status=='False')].type", conditions) == .string("Synced"))
    #expect(try value(".status.conditions[?(@.reason)].type", conditions) == nil)
    #expect(try value(".items[?(@.n>1)].n", #"{"items":[{"n":1},{"n":2},{"n":3}]}"#) == .number(2))
    #expect(try value(".items[?(@.n>=2)].n", #"{"items":[{"n":"1"},{"n":"2"}]}"#) == .string("2"))
  }

  @Test func searchesBelowWithTwoDots() throws {
    #expect(try value("..name", #"{"a":{"b":{"name":"deep"}}}"#) == .string("deep"))
    #expect(try value(".a...name", #"{"a":{"b":{"name":"deep"}}}"#) == .string("deep"))
    #expect(try value(".a.b..", #"{"a":{"b":7}}"#) == .number(7))
  }

  @Test func readsAUnionOfKeys() throws {
    #expect(try value(".m['a','b']", #"{"m":{"a":1,"b":2}}"#) == .number(1))
  }

  @Test func aPathThatDoesNotParseGivesNothing() throws {
    #expect(try value(".bar[", #"{"bar":1}"#) == nil)
    #expect(try value(".bar[?(@.a==)]", #"{"bar":[{"a":1}]}"#) == nil)
    #expect(try value(".bar[x]", #"{"bar":1}"#) == nil)
  }

  @Test func formatsAValueAsTheElectronCellDoes() throws {
    #expect(try text(".a", #"{"a":null}"#) == "")
    #expect(try text(".missing", #"{"a":1}"#) == "")
    #expect(try text(".a", #"{"a":3}"#) == "3")
    #expect(try text(".a", #"{"a":1.5}"#) == "1.5")
    #expect(try text(".a", #"{"a":true}"#) == "true")
    #expect(try text(".a", #"{"a":["x","y"]}"#) == "x, y")
    #expect(try text(".a", #"{"a":[["x","y"],"z"]}"#) == "x, y, z")
    #expect(try text(".a", #"{"a":{"b":"c","a":[1,"x"]}}"#) == #"{"a":[1,"x"],"b":"c"}"#)
    #expect(try text(".a[*].b", #"{"a":[{"b":1},{"b":2}]}"#) == "1, 2")
  }

  @Test func writesJSONWithTwoSpaces() throws {
    let value = try JSONValue.parse(Data(#"{"b":[1,{"c":null}],"a":"x\"y","e":{},"f":[]}"#.utf8))
    #expect(
      JSONText.stringify(value, indent: 2) == """
        {
          "a": "x\\"y",
          "b": [
            1,
            {
              "c": null
            }
          ],
          "e": {},
          "f": []
        }
        """)
    #expect(JSONText.stringify(value) == #"{"a":"x\"y","b":[1,{"c":null}],"e":{},"f":[]}"#)
  }

  @Test func startsEachWordOfAColumnNameWithACapital() {
    #expect("ready state".startCase == "Ready State")
    #expect("lastSchedule".startCase == "Last Schedule")
    #expect("Status".startCase == "Status")
    #expect("READY".startCase == "READY")
    #expect("a-b_c".startCase == "A B C")
    #expect("Node2".startCase == "Node 2")
  }
}
