/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import AppFeatures

@Suite struct StartHiddenTests {
  func openApplication(launchedAs kind: OSType? = nil) -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor.appleEvent(
      withEventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
      targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    if let kind {
      event.setParam(NSAppleEventDescriptor(enumCode: kind), forKeyword: AEKeyword(keyAEPropData))
    }
    return event
  }

  @Test func startsHiddenWhenOpenedAsALoginItem() {
    #expect(StartHidden.applies(launchEvent: openApplication(launchedAs: keyAELaunchedAsLogInItem), arguments: []))
  }

  @Test func showsTheWindowWhenOpenedOtherwise() {
    #expect(!StartHidden.applies(launchEvent: openApplication(), arguments: []))
    #expect(!StartHidden.applies(launchEvent: openApplication(launchedAs: keyAELaunchedAsServiceItem), arguments: []))
    #expect(!StartHidden.applies(launchEvent: nil, arguments: ["/Applications/Freelens.app/Contents/MacOS/Freelens"]))
  }

  @Test func anotherEventIsNotALaunchAtLogin() {
    let reopen = NSAppleEventDescriptor.appleEvent(
      withEventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
      targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    reopen.setParam(
      NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
    #expect(!StartHidden.applies(launchEvent: reopen, arguments: []))
  }

  @Test func theHiddenFlagStartsHidden() {
    #expect(StartHidden.applies(launchEvent: nil, arguments: ["Freelens", "--hidden"]))
  }
}
