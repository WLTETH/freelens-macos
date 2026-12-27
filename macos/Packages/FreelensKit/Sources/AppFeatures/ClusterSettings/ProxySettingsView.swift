/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

/// The Proxy page.
struct ProxySettingsView: View {
  let context: EntitySettingContext

  var body: some View {
    let id = context.entity.uid
    Form {
      SettingSection(
        title: "HTTP Proxy",
        hint:
          "Proxy for the connections of the views of this cluster to its Kubernetes API. Takes an http://, https:// or socks5:// URL. A proxy-url in the kubeconfig takes precedence. It is also HTTPS_PROXY in the terminal of this cluster. Reconnect the cluster and reopen its terminal after changing it."
      ) {
        CommitTextField(
          "HTTP Proxy", saved: context.store.model.preferences(of: id)?.httpsProxy ?? "",
          prompt: "http://<address>:<port>"
        ) { context.actions.saveProxy($0, of: id) }
      }
    }
    .settingsForm()
  }
}
