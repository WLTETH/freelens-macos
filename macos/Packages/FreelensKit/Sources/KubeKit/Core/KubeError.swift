/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// The `Status` object the API server sends for a failed request or in an `ERROR`
/// watch event. Mirrors `KubeStatus` of `packages/kube-object`.
public struct KubeStatus: Codable, Sendable, Hashable, Error {
  public var code: Int
  public var message: String
  public var reason: String
  public var status: String

  public init(code: Int, message: String = "", reason: String = "", status: String = "") {
    self.code = code
    self.message = message
    self.reason = reason
    self.status = status
  }

  private enum CodingKeys: String, CodingKey { case code, message, reason, status }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    code = try container.decodeIfPresent(Int.self, forKey: .code) ?? 0
    message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
    reason = try container.decodeIfPresent(String.self, forKey: .reason) ?? ""
    status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
  }

  /// `code: message`, as `getExplanation()` of the TypeScript class.
  public var explanation: String { "\(code): \(message.isEmpty ? (reason.isEmpty ? status : reason) : message)" }
}

/// Why a request to the cluster failed.
public enum KubeError: Error, Sendable, Hashable {
  /// The API server answered with a `Status`.
  case status(KubeStatus)
  /// The API server answered with an HTTP error that carries no `Status`.
  case http(Int)
  /// The body of an answer is not what the request needs.
  case invalidResponse(String)
  /// A watch that stayed open past its timeout without the server closing it.
  case watchStalled

  /// The HTTP status or `Status.code` of the failure, when it has one.
  public var code: Int? {
    switch self {
    case .status(let status): status.code
    case .http(let code): code
    case .invalidResponse, .watchStalled: nil
    }
  }
}

/// Whether `error` is the end of a cancelled task or request, which is not a failure.
func isAbortError(_ error: Error) -> Bool {
  error is CancellationError || (error as? URLError)?.code == .cancelled
}
