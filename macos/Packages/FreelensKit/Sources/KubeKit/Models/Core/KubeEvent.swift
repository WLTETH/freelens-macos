/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation

public struct EventSeries: Codable, Sendable, Equatable {
  public var count: Int?
  public var lastObservedTime: String?
}

public struct EventSource: Codable, Sendable, Equatable {
  public var component: String?
  public var host: String?
}

/// `KubeEvent` of `packages/kube-object` (kind `Event`): no spec, the fields are top level.
public struct KubeEvent: KubeModel {
  public static let resource = KubeResource(
    group: "", version: "v1", plural: "events", kind: "Event", isNamespaced: true)

  public var kind: String?
  public var apiVersion: String?
  public var metadata: KubeMetadata
  public var action: String?
  public var count: Int?
  public var eventTime: String?
  public var firstTimestamp: String?
  public var involvedObject: ObjectReference?
  public var lastTimestamp: String?
  public var message: String?
  public var reason: String?
  public var related: ObjectReference?
  public var reportingComponent: String?
  public var reportingInstance: String?
  public var series: EventSeries?
  public var source: EventSource?
  public var type: String?

  public var isWarning: Bool { type == "Warning" }

  /// `getSource()`: `component host`, else `reportingComponent reportingInstance`.
  public var sourceText: String {
    if let component = source?.component, !component.isEmpty { return "\(component) \(source?.host ?? "")" }
    if let reporting = reportingComponent, !reporting.isEmpty {
      return "\(reporting) \(reportingInstance ?? "")".trimmingCharacters(in: .whitespaces)
    }
    return "<unknown>"
  }

  /// `getCount()`.
  public var totalCount: Int { count ?? series?.count ?? 0 }
}
