/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// One event of a watch, as `IKubeWatchEvent` of `packages/kube-api`.
public enum WatchEvent<T: KubeObject>: Sendable {
  case added(T)
  case modified(T)
  case deleted(T)
  /// Only moves the resource version forward.
  case bookmark(resourceVersion: String)

  func mapObject(_ transform: (T) -> T) -> WatchEvent<T> {
    switch self {
    case .added(let object): .added(transform(object))
    case .modified(let object): .modified(transform(object))
    case .deleted(let object): .deleted(transform(object))
    case .bookmark: self
    }
  }

  /// Parses one line of a watch response. Throws the `Status` of an `ERROR` event;
  /// returns `nil` for a line that is not an event, which the TypeScript ignores too.
  static func parse(line: Data, decoder: JSONDecoder) throws -> WatchEvent<T>? {
    guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return nil }

    switch envelope.payload {
    case .status(let status): throw KubeError.status(status)
    case .object(let object):
      switch envelope.type {
      case "ADDED": return .added(object)
      case "MODIFIED": return .modified(object)
      case "DELETED": return .deleted(object)
      default: return nil
      }
    case .bookmark(let resourceVersion): return resourceVersion.map { .bookmark(resourceVersion: $0) }
    }
  }

  private struct Envelope: Decodable {
    enum Payload {
      case object(T)
      case status(KubeStatus)
      case bookmark(String?)
    }

    let type: String
    let payload: Payload

    private enum CodingKeys: String, CodingKey { case type, object }
    private struct BookmarkObject: Decodable {
      struct Metadata: Decodable { var resourceVersion: String? }
      var metadata: Metadata?
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      type = try container.decode(String.self, forKey: .type)

      switch type {
      case "ERROR": payload = .status(try container.decode(KubeStatus.self, forKey: .object))
      case "BOOKMARK":
        payload = .bookmark(try container.decode(BookmarkObject.self, forKey: .object).metadata?.resourceVersion)
      default: payload = .object(try container.decode(T.self, forKey: .object))
      }
    }
  }
}
