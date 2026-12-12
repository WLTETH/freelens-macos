/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import CryptoKit
import Foundation
import Security

/// Access to the freelens-proxy: a `URLSession` that trusts only the certificate the
/// pipe handshake pins, and requests that carry the proxy token.
public final class ProxyClient: Sendable {
  public let baseURL: URL
  public let session: URLSession
  private let token: String

  public init(handshake: PipeHandshake) {
    baseURL = URL(string: "https://\(PipeHandshake.loopbackHost):\(handshake.proxy.port)")!
    token = handshake.proxy.token

    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil

    let pin = CertificatePin(
      host: PipeHandshake.loopbackHost, port: handshake.proxy.port,
      certificateSha256: handshake.proxy.certificateSha256)
    session = URLSession(
      configuration: configuration, delegate: PinnedSessionDelegate(pin: pin), delegateQueue: nil)
  }

  /// A request for `path` (with query, if any) on the proxy, with the bearer token.
  public func request(path: String, method: String = "GET") -> URLRequest {
    var request = URLRequest(url: URL(string: path, relativeTo: baseURL)!.absoluteURL)
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    return request
  }

  /// A WebSocket to `path` on the proxy, for example a shell, with the bearer token.
  public func webSocketTask(path: String) -> URLSessionWebSocketTask {
    var request = request(path: path)
    var components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
    components.scheme = "wss"
    request.url = components.url
    return session.webSocketTask(with: request)
  }

  /// Cancels every task and releases the session.
  public func invalidate() {
    session.invalidateAndCancel()
  }
}

/// The certificate that the proxy must present, by the SHA-256 of its DER encoding.
public struct CertificatePin: Sendable, Hashable {
  public let host: String
  public let port: Int
  /// Lowercase hex.
  public let certificateSha256: String

  public init(host: String, port: Int, certificateSha256: String) {
    self.host = host
    self.port = port
    self.certificateSha256 = certificateSha256
  }

  /// Whether the server that presented `trust` at `host:port` is the pinned proxy.
  /// Only the leaf counts, and it must match exactly; the system trust store plays no
  /// part, as the proxy certificate is self-signed.
  public func accepts(trust: SecTrust?, host: String, port: Int) -> Bool {
    guard host == self.host, port == self.port, let trust,
      let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
    else { return false }

    return Self.constantTimeEqual(Self.sha256Hex(of: leaf), certificateSha256)
  }

  /// The lowercase hex SHA-256 of the DER encoding of `certificate`.
  public static func sha256Hex(of certificate: SecCertificate) -> String {
    let der = SecCertificateCopyData(certificate) as Data
    return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
  }

  static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
    let left = Array(lhs.utf8)
    let right = Array(rhs.utf8)
    guard left.count == right.count else { return false }
    return zip(left, right).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
  }

  /// The answer to an authentication challenge of the proxy session.
  func disposition(for challenge: URLAuthenticationChallenge) -> (
    URLSession.AuthChallengeDisposition, URLCredential?
  ) {
    let space = challenge.protectionSpace

    guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
      // The proxy authenticates with the bearer token only; refuse anything else.
      return (.cancelAuthenticationChallenge, nil)
    }

    guard accepts(trust: space.serverTrust, host: space.host, port: space.port),
      let trust = space.serverTrust
    else {
      return (.cancelAuthenticationChallenge, nil)
    }

    return (.useCredential, URLCredential(trust: trust))
  }
}

private final class PinnedSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
  let pin: CertificatePin

  init(pin: CertificatePin) { self.pin = pin }

  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (
    URLSession.AuthChallengeDisposition, URLCredential?
  ) {
    pin.disposition(for: challenge)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
  ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    pin.disposition(for: challenge)
  }

  // A redirect away from the proxy would carry the token to another server.
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    guard request.url?.host == pin.host, request.url?.port == pin.port else { return nil }
    return request
  }
}
