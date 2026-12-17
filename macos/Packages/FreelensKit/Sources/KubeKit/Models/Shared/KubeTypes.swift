/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import SidecarClient

/// A number or a string, as ports are in `targetPort` and probes (`IntOrString` of Kubernetes).
public enum IntOrString: Codable, Sendable, Equatable, CustomStringConvertible {
  case int(Int)
  case string(String)

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(Int.self) {
      self = .int(value)
    } else {
      self = .string(try container.decode(String.self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .int(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    }
  }

  public var description: String {
    switch self {
    case .int(let value): String(value)
    case .string(let value): value
    }
  }
}

/// `BaseKubeObjectCondition`, and the fields of the conditions of nodes (`lastHeartbeatTime`)
/// and pods (`lastProbeTime`).
public struct KubeCondition: Codable, Sendable, Equatable {
  public var type: String
  public var status: String
  public var reason: String?
  public var message: String?
  public var lastTransitionTime: String?
  public var lastHeartbeatTime: String?
  public var lastProbeTime: String?

  public init(
    type: String, status: String, reason: String? = nil, message: String? = nil, lastTransitionTime: String? = nil,
    lastHeartbeatTime: String? = nil, lastProbeTime: String? = nil
  ) {
    self.type = type
    self.status = status
    self.reason = reason
    self.message = message
    self.lastTransitionTime = lastTransitionTime
    self.lastHeartbeatTime = lastHeartbeatTime
    self.lastProbeTime = lastProbeTime
  }
}

public struct ObjectReference: Codable, Sendable, Equatable {
  public var apiVersion: String?
  public var fieldPath: String?
  public var kind: String?
  public var name: String?
  public var namespace: String?
  public var resourceVersion: String?
  public var uid: String?
}

public struct LocalObjectReference: Codable, Sendable, Equatable {
  public var name: String
}

public struct TypedLocalObjectReference: Codable, Sendable, Equatable {
  public var apiGroup: String?
  public var kind: String
  public var name: String
}

public struct SecretReference: Codable, Sendable, Equatable {
  public var name: String
  public var namespace: String?
}

public struct Toleration: Codable, Sendable, Equatable {
  public var key: String?
  public var `operator`: String?
  public var effect: String?
  public var value: String?
  public var tolerationSeconds: Int?
}

public struct LabelMatchExpression: Codable, Sendable, Equatable {
  public var key: String
  /// `In`, `NotIn`, `Exists` or `DoesNotExist`.
  public var `operator`: String
  public var values: [String]?
}

public struct LabelSelector: Codable, Sendable, Equatable {
  public var matchLabels: [String: String]?
  public var matchExpressions: [LabelMatchExpression]?

  /// `key:value` of each label, in the order of the keys.
  public var matchLabelStrings: [String] {
    JSKeyOrder.entries(matchLabels ?? [:]).map { "\($0.key):\($0.value)" }
  }
}

public struct ResourceRequirements: Codable, Sendable, Equatable {
  public var limits: [String: String]?
  public var requests: [String: String]?
}

public struct ContainerPort: Codable, Sendable, Equatable {
  public var containerPort: Int
  public var hostIP: String?
  public var hostPort: Int?
  public var name: String?
  public var protocolName: String?

  private enum CodingKeys: String, CodingKey {
    case containerPort, hostIP, hostPort, name
    case protocolName = "protocol"
  }
}

public struct EnvVar: Codable, Sendable, Equatable {
  public var name: String
  public var value: String?
  /// `configMapKeyRef`, `secretKeyRef`, `fieldRef` or `resourceFieldRef`, as sent.
  public var valueFrom: JSONValue?
}

public struct VolumeMount: Codable, Sendable, Equatable {
  public var name: String
  public var mountPath: String
  public var readOnly: Bool?
  public var mountPropagation: String?
  public var subPath: String?
  public var subPathExpr: String?
}

public struct HTTPGetAction: Codable, Sendable, Equatable {
  public var path: String?
  public var port: IntOrString?
  public var host: String?
  public var scheme: String?
}

public struct ExecAction: Codable, Sendable, Equatable {
  public var command: [String]?
}

public struct TCPSocketAction: Codable, Sendable, Equatable {
  public var port: IntOrString?
  public var host: String?
}

public struct Probe: Codable, Sendable, Equatable {
  public var exec: ExecAction?
  public var httpGet: HTTPGetAction?
  public var tcpSocket: TCPSocketAction?
  public var initialDelaySeconds: Int?
  public var timeoutSeconds: Int?
  public var periodSeconds: Int?
  public var successThreshold: Int?
  public var failureThreshold: Int?
  public var terminationGracePeriodSeconds: Int?
}

/// A container of a pod or of a pod template. The fields the views read are typed; the deep
/// ones (`lifecycle`, `securityContext`, `envFrom`) are kept as sent.
public struct Container: Codable, Sendable, Equatable {
  public var name: String
  public var image: String?
  public var imagePullPolicy: String?
  public var command: [String]?
  public var args: [String]?
  public var env: [EnvVar]?
  public var envFrom: [JSONValue]?
  public var ports: [ContainerPort]?
  public var resources: ResourceRequirements?
  public var volumeMounts: [VolumeMount]?
  public var livenessProbe: Probe?
  public var readinessProbe: Probe?
  public var startupProbe: Probe?
  public var lifecycle: JSONValue?
  public var securityContext: JSONValue?
  public var resizePolicy: JSONValue?
  /// `Always` for a sidecar among the init containers.
  public var restartPolicy: String?
  public var stdin: Bool?
  public var stdinOnce: Bool?
  public var tty: Bool?
  public var terminationMessagePath: String?
  public var terminationMessagePolicy: String?
  public var workingDir: String?
}

/// Which list of the pod spec a container came from, as `ContainersType`.
public enum ContainersType: String, Sendable, Equatable {
  case containers, initContainers, ephemeralContainers
}

public struct ContainerWithType: Sendable, Equatable {
  public var container: Container
  public var type: ContainersType
  public var name: String { container.name }
}

/// `PodTemplateSpec`: the metadata and spec of the pods a workload creates.
public struct PodTemplateSpec: Codable, Sendable, Equatable {
  public var metadata: KubeMetadata?
  public var spec: PodSpec?
}

extension KubeCondition {
  /// `isReady` of the conditions of an autoscaler.
  public var isReady: Bool { status == "True" }

  /// The tooltip of the conditions of an autoscaler: `message (lastTransitionTime)`, with the
  /// reason when there is no message.
  public var tooltip: String {
    let text = [message, reason].compactMap { $0 }.first { !$0.isEmpty } ?? ""
    return "\(text) (\(lastTransitionTime ?? ""))"
  }
}

extension PodTemplateSpec {
  /// `getNodeSelectors()` of the workloads: `key=value` of the node selector of the template.
  public var nodeSelectors: [String] { KubeLabels.stringify(spec?.nodeSelector) }
  /// `getTemplateLabels()`.
  public var labelStrings: [String] { KubeLabels.stringify(metadata?.labels) }
  public var tolerations: [Toleration] { spec?.tolerations ?? [] }
  /// `getAffinityNumber()`: the number of kinds of affinity the template sets.
  public var affinityNumber: Int {
    if case .object(let members)? = spec?.affinity { return members.count }
    return 0
  }

  /// `getImages()`: the image of each container, and of each init container with `includeInit`.
  public func images(includeInit: Bool = false) -> [String] {
    ((spec?.containers ?? []) + (includeInit ? spec?.initContainers ?? [] : [])).compactMap(\.image)
  }
}
