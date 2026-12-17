/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SwiftUI

/// The Proxy tab (`preference-items/proxy`).
struct ProxyPreferencesPage: View {
  let model: PreferencesModel

  var body: some View {
    PreferencePage {
      PreferenceSection(
        title: "HTTP Proxy",
        hint:
          "Proxy for the connections of the application: downloads, update checks, Helm and extensions. Takes an http://, https:// or socks5:// URL. It is also HTTPS_PROXY in the terminal outside clusters: reopen the terminal after changing it."
      ) {
        CommittingTextField(
          label: "HTTP Proxy", prompt: "Type proxy url (example: http://proxy.acme.org:8080)",
          value: model.preferences.httpsProxy ?? ""
        ) { model.change(.httpsProxy($0)) }
      }
      PreferenceSection(
        title: "Certificate Trust",
        hint:
          "This will make Freelens to trust ANY certificate authority without any validations. Needed with some corporate proxies that do certificate re-writing. Does not affect cluster communications!"
      ) {
        Toggle(
          "Allow untrusted Certificate Authorities",
          isOn: model.binding(\.allowUntrustedCAs, PreferenceChange.allowUntrustedCAs))
      }
    }
  }
}

/// The Marketplace tab of the Extensions group (`preference-items/marketplace`).
struct MarketplacePreferencesPage: View {
  let model: PreferencesModel

  var body: some View {
    PreferencePage {
      PreferenceSection(
        title: "Extension Marketplace Index",
        hint:
          "The list of extensions the Marketplace tab offers. Leave it empty to use the default index (\(MarketplaceDefaults.indexUrl))."
      ) {
        CommittingTextField(
          label: "Extension Marketplace Index", prompt: "Custom Marketplace Index URL...",
          value: model.preferences.marketplaceIndexUrl ?? "",
          validate: { URLRules.isEmptyOrHttps($0) ? nil : "An https:// URL, or empty for the default index" }
        ) { text in
          let value = text.trimmingCharacters(in: .whitespaces)
          if value.isEmpty || URLRules.isHttps(value) {
            model.change(.marketplaceIndexUrl(value.isEmpty ? nil : value))
          }
        }
      }
      PreferenceSection(
        title: "Extension Registry",
        hint:
          "The registry for installing extensions by name. Leave it empty to use the default registry (\(MarketplaceDefaults.registryUrl))."
      ) {
        CommittingTextField(
          label: "Extension Registry", prompt: "Custom Extension Registry URL...",
          value: model.preferences.extensionRegistryCustomUrl ?? "",
          validate: { URLRules.isEmptyOrUrl($0) ? nil : "A URL, or empty for the default registry" }
        ) { text in
          let value = text.trimmingCharacters(in: .whitespaces)
          if value.isEmpty {
            model.change(.extensionRegistry(customUrl: nil))
          } else if URLRules.isUrl(value) {
            model.change(.extensionRegistry(customUrl: value))
          }
        }
      }
    }
  }
}

/// The checks of the URL fields, as `new URL(value)` of the Electron app makes them: a URL has a
/// scheme.
enum URLRules {
  static func isUrl(_ value: String) -> Bool {
    guard let components = URLComponents(string: value), let scheme = components.scheme, !scheme.isEmpty else {
      return false
    }
    return true
  }

  static func isHttps(_ value: String) -> Bool {
    isUrl(value) && URLComponents(string: value)?.scheme?.lowercased() == "https"
  }

  static func isEmptyOrUrl(_ value: String) -> Bool {
    let value = value.trimmingCharacters(in: .whitespaces)
    return value.isEmpty || isUrl(value)
  }

  static func isEmptyOrHttps(_ value: String) -> Bool {
    let value = value.trimmingCharacters(in: .whitespaces)
    return value.isEmpty || isHttps(value)
  }
}
