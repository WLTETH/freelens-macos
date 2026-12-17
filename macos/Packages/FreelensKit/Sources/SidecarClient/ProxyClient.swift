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
  /// `path` must start with one `/`: anything that could name another server, such as
  /// an absolute URL or `//host`, throws `invalidProxyPath`, so the token never leaves
  /// the proxy.
  public func request(path: String, method: String = "GET") throws -> URLRequest {
    var request = URLRequest(url: try url(path: path))
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    return request
  }

  /// A WebSocket to `path` on the proxy, for example a shell, with the bearer token.
  /// `path` follows the rules of `request(path:method:)`.
  public func webSocketTask(path: String) throws -> URLSessionWebSocketTask {
    var request = try request(path: path)
    var components = URLComponents(url: try url(path: path), resolvingAgainstBaseURL: false)!
    components.scheme = "wss"
    request.url = components.url
    return session.webSocketTask(with: request)
  }

  func url(path: String) throws -> URL {
    guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("#"),
      // Parsed on its own first: setting an invalid percentEncodedPath traps.
      let parsed = URLComponents(string: "https://\(PipeHandshake.loopbackHost)\(path)"),
      var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
    else { throw SidecarClientError.invalidProxyPath(path) }

    components.percentEncodedPath = parsed.percentEncodedPath
    components.percentEncodedQuery = parsed.percentEncodedQuery

    guard let url = components.url, url.scheme == baseURL.scheme, url.host == baseURL.host,
      url.port == baseURL.port
    else { throw SidecarClientError.invalidProxyPath(path) }

    return url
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

  /// Whether the proxy session may follow a redirect to `url`: only over HTTPS, and
  /// only to the pinned host and port. Anything else would carry the token elsewhere,
  /// or in plain text.
  func allowsRedirect(to url: URL?) -> Bool {
    url?.scheme == "https" && url?.host == host && url?.port == port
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
    pin.allowsRedirect(to: request.url) ? request : nil
  }
}
