/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

/// Deep links and the Licenses page of the main window. The app makes one, and calls `connect`
/// each time the sidecar is ready.
@MainActor
public final class NavigationFeature {
  public let deepLinks: DeepLinkRouter
  public let licenses = LicensesModel()

  public init(model: ShellModel) {
    deepLinks = DeepLinkRouter(model: model)
    model.pageProviders.append(LicensesPageProvider(licenses: licenses))
  }

  public func connect(to messaging: any ShellMessaging) async {
    licenses.load(from: messaging)
    await deepLinks.connect(to: messaging)
  }

  public func disconnect() {
    licenses.cancel()
    deepLinks.disconnect()
  }
}
