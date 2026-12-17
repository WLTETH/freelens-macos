/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// A port forward of a pod or a service (`ForwardedPort` and `PortForwardItem` of the Electron app).
struct ForwardedPort: Identifiable, Hashable, Sendable {
  enum Status: String, Sendable {
    case active = "Active"
    case disabled = "Disabled"
  }

  /// The resource type kubectl takes: `pod` or `service`.
  var kind: String
  var namespace: String
  var name: String
  /// The port of the pod or the service.
  var port: Int
  /// The local port; 0 asks for any free port.
  var forwardPort: Int
  var protocolName: String
  var status: Status
  /// The addresses to listen on, comma separated.
  var address: String

  static let defaultProtocol = "http"
  static let defaultAddress = "localhost"

  init(
    kind: String, namespace: String, name: String, port: Int, forwardPort: Int = 0, protocolName: String? = nil,
    status: Status? = nil, address: String? = nil
  ) {
    self.kind = kind
    self.namespace = namespace
    self.name = name
    self.port = port
    self.forwardPort = forwardPort
    self.protocolName = protocolName ?? Self.defaultProtocol
    self.status = status ?? .active
    self.address = address ?? Self.defaultAddress
  }

  /// `getId`: the id of the row and of the `forwardport` parameter of the page.
  var id: String { "\(namespace)-\(kind)-\(name):\(port)" }

  /// Whether the two name the same forward, as `portForwardsEqual` decides: the local port, the
  /// protocol, the address and the status do not count.
  func isSame(as other: ForwardedPort) -> Bool {
    kind == other.kind && name == other.name && namespace == other.namespace && port == other.port
  }

  /// `getSearchFields`.
  var searchFields: [String] {
    [name, namespace, kind, String(port), String(forwardPort), status.rawValue]
  }

  /// The address the browser opens (`portForwardAddress`): the first of the addresses, as an
  /// address, with the protocol and the local port.
  var browserAddress: String {
    let first = address.split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? address
    let host = first.trimmingCharacters(in: .whitespaces)
    return "\(protocolName)://\(host):\(forwardPort)"
  }

  /// The protocol a port name suggests (`predictProtocol`).
  static func predictProtocol(_ portName: String?) -> String {
    portName == "https" ? "https" : "http"
  }
}

// MARK: The stored shape

extension ForwardedPort {
  /// Reads one entry of the `port_forwards` of the frame storage. An entry the Electron app wrote
  /// has every field; an older one lacks the status (read as active), the protocol or the address.
  /// A number may be stored as text. An entry without a kind, a name or a port is skipped.
  init?(stored value: JSONValue) {
    func number(_ key: String) -> Int? {
      switch value[key] {
      case .number(let number)? where number.isFinite: Int(exactly: number.rounded())
      case .string(let text)?: Int(text.trimmingCharacters(in: .whitespaces))
      default: nil
      }
    }
    guard let kind = value["kind"]?.stringValue, !kind.isEmpty, let name = value["name"]?.stringValue,
      !name.isEmpty, let port = number("port")
    else { return nil }
    self.init(
      kind: kind, namespace: value["namespace"]?.stringValue ?? "", name: name, port: port,
      forwardPort: number("forwardPort") ?? 0, protocolName: value["protocol"]?.stringValue,
      status: value["status"]?.stringValue.flatMap(Status.init(rawValue:)), address: value["address"]?.stringValue)
  }

  /// The entry the Electron app writes (`PortForwardItem`): all eight fields.
  var stored: JSONValue {
    .object([
      "kind": .string(kind), "namespace": .string(namespace), "name": .string(name),
      "port": .number(Double(port)), "forwardPort": .number(Double(forwardPort)),
      "protocol": .string(protocolName), "status": .string(status.rawValue), "address": .string(address),
    ])
  }
}
