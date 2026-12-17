/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Security
import Testing

@testable import SidecarClient

@Suite struct ProxyClientTests {
  /// Two self-signed test certificates for 127.0.0.1, DER in base64. Only the public
  /// certificates are here; their keys were thrown away.
  static let certificateA =
    "MIICKDCCAc6gAwIBAgIJAK5+2nlr7kwcMAoGCCqGSM49BAMCMBQxEjAQBgNVBAMMCTEyNy4wLjAuMTAgFw0yNjEyMTIxNTQ2NDZaGA8yMTI2MTExODE1NDY0NlowFDESMBAGA1UEAwwJMTI3LjAuMC4xMIIBSzCCAQMGByqGSM49AgEwgfcCAQEwLAYHKoZIzj0BAQIhAP////8AAAABAAAAAAAAAAAAAAAA////////////////MFsEIP////8AAAABAAAAAAAAAAAAAAAA///////////////8BCBaxjXYqjqT57PrvVV2mIa8ZR0GsMxTsPY7zjw+J9JgSwMVAMSdNgiG5wSTamZ44ROdJreBn36QBEEEaxfR8uEsQkf4vOblY6RA8ncDfYEt6zOg9KE5RdiYwpZP40Li/hp/m47n60p8D54WK84zV2sxXs7LtkBoN79R9QIhAP////8AAAAA//////////+85vqtpxeehPO5ysL8YyVRAgEBA0IABGdHNmUyeEtHkSQjGWBImEZ5QdN+DWbTpz0MJvw/Gf0c54Ejd0OCbP8UNOiL2fPRBUYszvmVPxVxxSNTz5x1GDSjEzARMA8GA1UdEQQIMAaHBH8AAAEwCgYIKoZIzj0EAwIDSAAwRQIgURLxqVs0NVd6blSCMZUivc40v+wwm/a4TQnSfcyWztsCIQD7KSTeVd9U8wVum4uEPk7tQSp/2cPuOYIp54/OYchRQQ=="
  static let certificateASha256 = "c255ec6dc820027211aaffb1ccb10b7ed18cf840669b47fe3a81b6facdeaa77d"
  static let certificateB =
    "MIICKDCCAc6gAwIBAgIJAMnZYWATxiIVMAoGCCqGSM49BAMCMBQxEjAQBgNVBAMMCTEyNy4wLjAuMTAgFw0yNjEyMTIxNTQ2NDZaGA8yMTI2MTExODE1NDY0NlowFDESMBAGA1UEAwwJMTI3LjAuMC4xMIIBSzCCAQMGByqGSM49AgEwgfcCAQEwLAYHKoZIzj0BAQIhAP////8AAAABAAAAAAAAAAAAAAAA////////////////MFsEIP////8AAAABAAAAAAAAAAAAAAAA///////////////8BCBaxjXYqjqT57PrvVV2mIa8ZR0GsMxTsPY7zjw+J9JgSwMVAMSdNgiG5wSTamZ44ROdJreBn36QBEEEaxfR8uEsQkf4vOblY6RA8ncDfYEt6zOg9KE5RdiYwpZP40Li/hp/m47n60p8D54WK84zV2sxXs7LtkBoN79R9QIhAP////8AAAAA//////////+85vqtpxeehPO5ysL8YyVRAgEBA0IABOSiIogSaALg3H9taaQO1XPGKmLqzz7J+OWHBwvF+krKybJThP5Bs7E5sJi/00u0d+7PlMkLPiepOL8UbPkmOY6jEzARMA8GA1UdEQQIMAaHBH8AAAEwCgYIKoZIzj0EAwIDSAAwRQIge4WiUddFcyF8ikkXNtnbgRIzUfM4EpJHt7ZIidVn43ICIQCQru+j6xDB2tOyu+CdXnWlbXTrrEBKo0RR9C49JFthCA=="
  static let certificateBSha256 = "88242f65a0f8c88b9bb4edfc21618922592e6861f20d8ba5f06561235d9d3c0d"

  static func certificate(_ base64: String) throws -> SecCertificate {
    let der = try #require(Data(base64Encoded: base64))
    return try #require(SecCertificateCreateWithData(nil, der as CFData))
  }

  static func trust(_ base64: String) throws -> SecTrust {
    var trust: SecTrust?
    let status = SecTrustCreateWithCertificates(try certificate(base64), SecPolicyCreateSSL(true, nil), &trust)
    #expect(status == errSecSuccess)
    return try #require(trust)
  }

  let pin = CertificatePin(host: "127.0.0.1", port: 49153, certificateSha256: certificateASha256)

  @Test func hashesTheDEROfTheCertificate() throws {
    #expect(CertificatePin.sha256Hex(of: try Self.certificate(Self.certificateA)) == Self.certificateASha256)
    #expect(CertificatePin.sha256Hex(of: try Self.certificate(Self.certificateB)) == Self.certificateBSha256)
  }

  @Test func acceptsThePinnedCertificate() throws {
    #expect(pin.accepts(trust: try Self.trust(Self.certificateA), host: "127.0.0.1", port: 49153))
  }

  @Test func rejectsAWrongPin() throws {
    #expect(!pin.accepts(trust: try Self.trust(Self.certificateB), host: "127.0.0.1", port: 49153))

    let wrongPin = CertificatePin(host: "127.0.0.1", port: 49153, certificateSha256: Self.certificateBSha256)
    #expect(!wrongPin.accepts(trust: try Self.trust(Self.certificateA), host: "127.0.0.1", port: 49153))

    let uppercasePin = CertificatePin(
      host: "127.0.0.1", port: 49153, certificateSha256: Self.certificateASha256.uppercased())
    #expect(!uppercasePin.accepts(trust: try Self.trust(Self.certificateA), host: "127.0.0.1", port: 49153))
  }

  @Test func rejectsTheRightCertificateElsewhere() throws {
    let trust = try Self.trust(Self.certificateA)

    #expect(!pin.accepts(trust: trust, host: "localhost", port: 49153))
    #expect(!pin.accepts(trust: trust, host: "127.0.0.1", port: 49154))
    #expect(!pin.accepts(trust: nil, host: "127.0.0.1", port: 49153))
  }

  @Test func refusesChallengesOtherThanServerTrust() {
    for method in [
      NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodClientCertificate,
      NSURLAuthenticationMethodServerTrust,
    ] {
      let space = URLProtectionSpace(
        host: "127.0.0.1", port: 49153, protocol: NSURLProtectionSpaceHTTPS, realm: nil, authenticationMethod: method)
      let challenge = URLAuthenticationChallenge(
        protectionSpace: space, proposedCredential: nil, previousFailureCount: 0, failureResponse: nil, error: nil,
        sender: ChallengeSender())

      // A protection space built by hand has no server trust, so even the server
      // trust challenge is refused.
      let (disposition, credential) = pin.disposition(for: challenge)
      #expect(disposition == .cancelAuthenticationChallenge)
      #expect(credential == nil)
    }
  }

  @Test func followsARedirectOnlyOverHTTPSToTheProxy() {
    #expect(pin.allowsRedirect(to: URL(string: "https://127.0.0.1:49153/api")))
    #expect(!pin.allowsRedirect(to: URL(string: "http://127.0.0.1:49153/api")))
    #expect(!pin.allowsRedirect(to: URL(string: "wss://127.0.0.1:49153/api")))
    #expect(!pin.allowsRedirect(to: URL(string: "https://127.0.0.1:49154/api")))
    #expect(!pin.allowsRedirect(to: URL(string: "https://10.0.0.5:49153/api")))
    #expect(!pin.allowsRedirect(to: nil))
  }

  @Test func comparesInConstantTimeAndExactly() {
    #expect(CertificatePin.constantTimeEqual("abc", "abc"))
    #expect(!CertificatePin.constantTimeEqual("abc", "abd"))
    #expect(!CertificatePin.constantTimeEqual("abc", "abcd"))
    #expect(!CertificatePin.constantTimeEqual("", "a"))
  }

  @Test func buildsRequestsWithTheProxyToken() throws {
    let client = ProxyClient(handshake: try Fixtures.handshake)
    defer { client.invalidate() }

    let request = try client.request(path: "/api/v1/pods?watch=1", method: "PATCH")
    #expect(request.url?.absoluteString == "https://127.0.0.1:49153/api/v1/pods?watch=1")
    #expect(request.httpMethod == "PATCH")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer dGVzdC1wcm94eS10b2tlbg")

    let socket = try client.webSocketTask(path: "/api?shell=pod")
    #expect(socket.originalRequest?.url?.absoluteString == "wss://127.0.0.1:49153/api?shell=pod")
    #expect(socket.originalRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer dGVzdC1wcm94eS10b2tlbg")
    socket.cancel()
  }

  static let foreignPaths = [
    "http://10.0.0.5/x", "https://127.0.0.1:49153/x", "//10.0.0.5/x", "", "api/v1", "?x=1", "/x#y",
    "\\\\10.0.0.5/x",
  ]

  @Test(arguments: foreignPaths)
  func refusesAPathThatCouldLeaveTheProxy(path: String) throws {
    let client = ProxyClient(handshake: try Fixtures.handshake)
    defer { client.invalidate() }

    #expect(throws: SidecarClientError.invalidProxyPath(path)) { try client.request(path: path) }
    #expect(throws: SidecarClientError.invalidProxyPath(path)) { try client.webSocketTask(path: path) }
  }

  @Test func keepsAnEncodedPathAndQuery() throws {
    let client = ProxyClient(handshake: try Fixtures.handshake)
    defer { client.invalidate() }

    let url = try client.request(path: "/api/v1/namespaces/a%2Fb/pods?labelSelector=app%3Dx&watch=1").url
    #expect(url?.absoluteString == "https://127.0.0.1:49153/api/v1/namespaces/a%2Fb/pods?labelSelector=app%3Dx&watch=1")
    #expect(try client.request(path: "/@10.0.0.5").url?.host == "127.0.0.1")
  }
}

private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
  func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
  func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
  func cancel(_ challenge: URLAuthenticationChallenge) {}
}
