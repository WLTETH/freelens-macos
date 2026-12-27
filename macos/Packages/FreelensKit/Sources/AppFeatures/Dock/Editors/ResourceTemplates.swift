/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// The templates of the "Create resource" tab: the user's, from the templates folder that main
/// watches, then those of the app.
struct TemplateGroup: Equatable, Identifiable {
  struct Template: Equatable, Identifiable {
    var label: String
    var value: String
    var id: String { label }
  }

  var label: String
  var options: [Template]
  var id: String { label }

  /// The copies of `packages/resource-templates`, named `.template` so that no formatter changes them.
  static let builtIn = TemplateGroup(
    label: "lens",
    options: (Bundle.module.urls(forResourcesWithExtension: "template", subdirectory: "Templates") ?? [])
      .compactMap { url in
        (try? String(contentsOf: url, encoding: .utf8)).map {
          Template(label: url.deletingPathExtension().lastPathComponent, value: $0)
        }
      }
      .sorted { $0.label < $1.label })

  static let initialChannel = "initial-user-resource-templates"
  static let updateChannel = "user-resource-templates-update"

  /// The groups of the answer of main.
  static func groups(_ value: JSONValue) -> [TemplateGroup] {
    guard case .array(let groups) = value else { return [] }
    return groups.compactMap { group in
      guard let label = group["label"]?.stringValue, case .array(let options)? = group["options"] else { return nil }
      return TemplateGroup(
        label: label,
        options: options.compactMap { option in
          guard let label = option["label"]?.stringValue, let value = option["value"]?.stringValue else { return nil }
          return Template(label: label, value: value)
        })
    }
  }

  /// Asks for the user's templates and follows their changes, until the task is cancelled.
  static func follow(_ messaging: any ShellMessaging, update: @MainActor ([TemplateGroup]) -> Void) async {
    let messages = try? await messaging.messages(on: updateChannel)
    if let answer = try? await messaging.request(initialChannel, payload: .null) { await update(groups(answer)) }
    guard let messages else { return }
    do {
      for try await message in messages { await update(groups(message)) }
    } catch {}
  }
}
