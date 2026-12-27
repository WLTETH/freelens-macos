/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import SwiftUI
import os

/// The PEM certificate blocks found under one key of the data of a secret (`SecretCertificateBlocks`).
struct SecretCertificateBlocks: Equatable, Hashable, Sendable {
  var key: String
  var pems: [String]
}

/// What the details show of one certificate (`CertificateInfo`). The times are epoch milliseconds.
struct CertificateInfo: Equatable, Sendable {
  var commonName: String?
  var organization: String?
  var issuer: String
  var dnsNames: [String]
  var ipAddresses: [String]
  var serialNumber: String
  var notBefore: Double
  var notAfter: Double
}

/// The certificates read under one key, in the order of the blocks (`SecretKeyCertificates`).
struct SecretKeyCertificates: Equatable, Sendable {
  var key: String
  var certificates: [CertificateInfo]
}

/// The certificates of a secret: the main process parses them, as in the Electron app.
enum SecretCertificates {
  static let channel = "parse-secret-certificates"

  /// How long before its expiry a certificate is marked as expiring soon.
  static let expiresSoon: Double = 30 * 24 * 60 * 60 * 1000

  private static let block = try! NSRegularExpression(
    pattern: #"-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----"#)

  /// `extractCertificateBlocks`: the PEM certificate blocks in the base64 data of a secret, per key,
  /// in the order of the keys. Only the blocks are returned, so that a private key next to a
  /// certificate is never sent. A key whose value holds no certificate is left out.
  static func blocks(keys: [String], values: [String: String]) -> [SecretCertificateBlocks] {
    keys.compactMap { key in
      guard let value = values[key], !value.isEmpty, let decoded = ConfigBase64.decode(value) else { return nil }
      let range = NSRange(decoded.startIndex..., in: decoded)
      let pems = block.matches(in: decoded, range: range).compactMap { match in
        Range(match.range, in: decoded).map { String(decoded[$0]) }
      }
      return pems.isEmpty ? nil : SecretCertificateBlocks(key: key, pems: pems)
    }
  }

  static func payload(_ blocks: [SecretCertificateBlocks]) -> JSONValue {
    .array(blocks.map { ["key": .string($0.key), "pems": .array($0.pems.map(JSONValue.string))] })
  }

  /// Reads the answer of the channel; an entry that is not of the expected shape is left out.
  static func certificates(from response: JSONValue) -> [SecretKeyCertificates] {
    guard case .array(let keys) = response else { return [] }
    return keys.compactMap { entry -> SecretKeyCertificates? in
      guard let key = entry["key"]?.stringValue, case .array(let items)? = entry["certificates"] else { return nil }
      return SecretKeyCertificates(key: key, certificates: items.compactMap(info))
    }
  }

  private static func info(_ value: JSONValue) -> CertificateInfo? {
    guard let issuer = value["issuer"]?.stringValue, let serial = value["serialNumber"]?.stringValue,
      case .number(let notBefore)? = value["notBefore"], case .number(let notAfter)? = value["notAfter"]
    else { return nil }
    func strings(_ key: String) -> [String] {
      if case .array(let items)? = value[key] { return items.compactMap(\.stringValue) }
      return []
    }
    return CertificateInfo(
      commonName: value["commonName"]?.stringValue, organization: value["organization"]?.stringValue, issuer: issuer,
      dnsNames: strings("dnsNames"), ipAddresses: strings("ipAddresses"), serialNumber: serial, notBefore: notBefore,
      notAfter: notAfter)
  }

  /// The title of a certificate: its key, or `key (n/m)` for each certificate of a chain under one key.
  static func title(key: String, index: Int, count: Int) -> String {
    count > 1 ? "\(key) (\(index + 1)/\(count))" : key
  }

  struct Expiry: Equatable {
    var text: String
    var isExpired: Bool
    var expiresSoon: Bool
  }

  /// `describeExpiry`: the time left until the expiry, or passed since it.
  static func expiry(notAfter: Double, now: Double) -> Expiry {
    let remaining = notAfter - now
    if remaining <= 0 {
      return Expiry(
        text: "\(KubeDuration.format(milliseconds: -remaining, compact: false)) ago", isExpired: true,
        expiresSoon: false)
    }
    return Expiry(
      text: "in \(KubeDuration.format(milliseconds: remaining, compact: false))", isExpired: false,
      expiresSoon: remaining <= expiresSoon)
  }

  /// A time in the format of the system (`LocaleDate`).
  static func localeDate(_ milliseconds: Double) -> String {
    Date(timeIntervalSince1970: milliseconds / 1000).formatted(date: .abbreviated, time: .standard)
  }
}

/// The "Certificates" section of the details of a secret. It shows nothing while no value holds a
/// certificate that parses.
struct SecretCertificatesView: View {
  let blocks: [SecretCertificateBlocks]
  let messaging: (any ShellMessaging)?
  @State private var certificates: [SecretKeyCertificates] = []

  private static let logger = Logger(subsystem: "app.freelens", category: "SecretCertificates")

  var body: some View {
    Group {
      if !certificates.isEmpty {
        DetailSectionTitle("Certificates")
        ForEach(Array(certificates.enumerated()), id: \.offset) { _, entry in
          ForEach(Array(entry.certificates.enumerated()), id: \.offset) { index, certificate in
            CertificateDetails(
              title: SecretCertificates.title(key: entry.key, index: index, count: entry.certificates.count),
              certificate: certificate)
          }
        }
      }
    }
    // The blocks are compared by value, so that editing any other value does not ask again.
    .task(id: blocks) {
      certificates = await Self.load(blocks, messaging: messaging)
    }
  }

  /// `requestSecretCertificates`: a failed request leaves the section empty.
  static func load(_ blocks: [SecretCertificateBlocks], messaging: (any ShellMessaging)?) async
    -> [SecretKeyCertificates]
  {
    guard !blocks.isEmpty, let messaging else { return [] }
    do {
      let answer = try await messaging.request(SecretCertificates.channel, payload: SecretCertificates.payload(blocks))
      switch ChannelResult(answer) {
      case .success(let response): return SecretCertificates.certificates(from: response)
      case .failure(let message):
        logger.warning("Failed to read the certificates of the secret: \(message, privacy: .public)")
        return []
      }
    } catch {
      logger.warning("Failed to read the certificates of the secret: \(String(describing: error), privacy: .public)")
      return []
    }
  }
}

private struct CertificateDetails: View {
  let title: String
  let certificate: CertificateInfo

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title)
        .font(.subheadline.weight(.semibold))
        .padding(.top, 12)
        .padding(.bottom, 4)
        .textSelection(.enabled)
      if let commonName = certificate.commonName, !commonName.isEmpty {
        DetailRow("Common Name", value: commonName)
      }
      if let organization = certificate.organization, !organization.isEmpty {
        DetailRow("Organization", value: organization)
      }
      if !certificate.issuer.isEmpty {
        DetailRow("Issuer", value: certificate.issuer)
      }
      if !certificate.dnsNames.isEmpty {
        DetailRow("DNS Names", value: certificate.dnsNames.joined(separator: ", "))
      }
      if !certificate.ipAddresses.isEmpty {
        DetailRow("IP Addresses", value: certificate.ipAddresses.joined(separator: ", "))
      }
      DetailRow("Serial Number", value: certificate.serialNumber)
      DetailRow("Not Before", value: SecretCertificates.localeDate(certificate.notBefore))
      DetailRow("Expires") {
        // The expiry moves on while the details stay open: every second while the duration shows
        // seconds, under three hours away, and every minute otherwise.
        let interval: TimeInterval =
          abs(certificate.notAfter - Date().timeIntervalSince1970 * 1000) < 3 * 3600 * 1000 ? 1 : 60
        TimelineView(.periodic(from: .now, by: interval)) { timeline in
          let expiry = SecretCertificates.expiry(
            notAfter: certificate.notAfter, now: timeline.date.timeIntervalSince1970 * 1000)
          Text("\(expiry.text) (\(SecretCertificates.localeDate(certificate.notAfter)))")
            .foregroundStyle(
              expiry.isExpired
                ? AnyShapeStyle(StatusTone.error.text)
                : expiry.expiresSoon ? AnyShapeStyle(StatusTone.warning.text) : AnyShapeStyle(.primary))
        }
      }
    }
  }
}
