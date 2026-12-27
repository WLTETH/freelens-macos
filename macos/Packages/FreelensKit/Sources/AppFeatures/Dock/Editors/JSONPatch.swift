/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import KubeKit

/// One operation of an `application/json-patch+json` body.
struct JSONPatchOperation: Equatable {
  var op: String
  var path: String
  var value: KubeOrderedValue?

  var ordered: KubeOrderedValue {
    var members: [KubeOrderedValue.Member] = [.init("op", .string(op)), .init("path", .string(path))]
    if let value { members.append(.init("value", value)) }
    return .object(members)
  }
}

/// `createPatch` of rfc6902, which the Electron app saves a resource with: the same operations in
/// the same order.
enum JSONPatch {
  static func diff(_ input: KubeOrderedValue, _ output: KubeOrderedValue, path: String = "") -> [JSONPatchOperation] {
    switch (input, output) {
    case (.array(let left), .array(let right)): arrays(left, right, path: path)
    case (.object(let left), .object(let right)): objects(left, right, path: path)
    default: input == output ? [] : [JSONPatchOperation(op: "replace", path: path, value: output)]
    }
  }

  private static func child(_ path: String, _ token: String) -> String {
    path + "/" + token.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
  }

  /// Removed keys, then added ones, then what differs in the keys of both.
  private static func objects(
    _ input: [KubeOrderedValue.Member], _ output: [KubeOrderedValue.Member], path: String
  ) -> [JSONPatchOperation] {
    let before = Dictionary(input.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
    let after = Dictionary(output.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
    var operations = input.filter { after[$0.key] == nil }.map {
      JSONPatchOperation(op: "remove", path: child(path, $0.key))
    }
    operations += output.filter { before[$0.key] == nil }.map {
      JSONPatchOperation(op: "add", path: child(path, $0.key), value: $0.value)
    }
    for member in input {
      if let other = after[member.key] { operations += diff(member.value, other, path: child(path, member.key)) }
    }
    return operations
  }

  private enum Step { case same, remove, add, replace }

  private struct Cell: Hashable {
    var i: Int
    var j: Int
  }

  /// The shortest list of additions, removals and replacements (the edit distance). On a tie a
  /// removal wins over an addition, and an addition over a replacement.
  private static func arrays(
    _ input: [KubeOrderedValue], _ output: [KubeOrderedValue], path: String
  ) -> [JSONPatchOperation] {
    var memo: [Cell: (cost: Int, step: Step)] = [Cell(i: 0, j: 0): (0, .same)]
    // A stack in place of the recursion of rfc6902, so that a long list cannot overflow.
    var stack = [Cell(i: input.count, j: output.count)]
    while let cell = stack.last {
      if memo[cell] != nil {
        stack.removeLast()
        continue
      }
      let (i, j) = (cell.i, cell.j)
      if i > 0, j > 0, input[i - 1] == output[j - 1] {
        let previous = Cell(i: i - 1, j: j - 1)
        if let found = memo[previous] {
          memo[cell] = (found.cost, .same)
        } else {
          stack.append(previous)
        }
        continue
      }
      var alternatives: [(Cell, Step)] = []
      if i > 0 { alternatives.append((Cell(i: i - 1, j: j), .remove)) }
      if j > 0 { alternatives.append((Cell(i: i, j: j - 1), .add)) }
      if i > 0, j > 0 { alternatives.append((Cell(i: i - 1, j: j - 1), .replace)) }
      let missing = alternatives.map(\.0).filter { memo[$0] == nil }
      if !missing.isEmpty {
        stack += missing
        continue
      }
      var best: (cost: Int, step: Step) = (Int.max, .same)
      for (previous, step) in alternatives where memo[previous]!.cost + 1 < best.cost {
        best = (memo[previous]!.cost + 1, step)
      }
      memo[cell] = best
    }

    var steps: [(step: Step, cell: Cell)] = []
    var cell = Cell(i: input.count, j: output.count)
    while cell.i > 0 || cell.j > 0 {
      let step = memo[cell]!.step
      steps.append((step, cell))
      if step != .add { cell.i -= 1 }
      if step != .remove { cell.j -= 1 }
    }

    var operations: [JSONPatchOperation] = []
    var padding = 0
    for (step, cell) in steps.reversed() {
      // `index` of rfc6902: the item of the input before the place of the step.
      let index = cell.i - 1
      switch step {
      case .same: continue
      case .add:
        let place = index + 1 + padding
        let token = place < input.count + padding ? String(place) : "-"
        operations.append(JSONPatchOperation(op: "add", path: child(path, token), value: output[cell.j - 1]))
        padding += 1
      case .remove:
        operations.append(JSONPatchOperation(op: "remove", path: child(path, String(index + padding))))
        padding -= 1
      case .replace:
        operations += diff(input[index], output[cell.j - 1], path: child(path, String(index + padding)))
      }
    }
    return operations
  }
}
