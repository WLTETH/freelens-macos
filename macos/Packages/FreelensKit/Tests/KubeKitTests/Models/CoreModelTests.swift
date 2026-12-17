/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import KubeKit

@Suite struct CoreModelTests {
  private func pod(_ json: String) throws -> Pod {
    try decode(Pod.self, #"{"metadata":{"name":"p","namespace":"ns"},\#(json)}"#)
  }

  @Test func podStatusFollowsPhaseAndReadiness() throws {
    let ready = #"{"type":"Ready","status":"True"}"#
    #expect(try pod(#""status":{"phase":"Running","conditions":[\#(ready)]}"#).phase == .running)
    #expect(try pod(#""status":{"phase":"Running"}"#).phase == .pending)
    #expect(try pod(#""status":{"phase":"Failed"}"#).phase == .failed)
    #expect(try pod(#""status":{"phase":"Succeeded"}"#).phase == .succeeded)
    #expect(try pod(#""status":{"phase":"Failed","reason":"Evicted"}"#).phase == .evicted)
    #expect(try pod(#""status":{}"#).phase == .pending)
  }

  @Test func podStatusMessageShowsTerminatingAndFinalizing() throws {
    func message(_ metadata: String, _ status: String) throws -> String {
      try decode(Pod.self, #"{"metadata":{"name":"p"\#(metadata)},"status":\#(status)}"#).statusMessage
    }
    let deleting = #","deletionTimestamp":"2026-01-01T00:00:00Z""#
    let running = #"{"phase":"Running","containerStatuses":[{"name":"a","state":{"running":{}}}]}"#
    let stopped = #"{"phase":"Running","containerStatuses":[{"name":"a","state":{"terminated":{"exitCode":0}}}]}"#
    #expect(try message(deleting, running) == "Terminating")
    #expect(try message(deleting + #","finalizers":["f"]"#, stopped) == "Finalizing")
    #expect(try message(deleting, stopped) == "Running")
    #expect(try message("", #"{"reason":"Evicted"}"#) == "Evicted")
    #expect(try message("", "{}") == "Waiting")
  }

  @Test func podCountsRestartsOfContainersOnly() throws {
    let object = try pod(
      #""status":{"containerStatuses":[{"name":"a","restartCount":2},{"name":"b","restartCount":3}],"initContainerStatuses":[{"name":"i","restartCount":9}]}"#
    )
    #expect(object.restartsCount == 5)
    #expect(object.containerStatuses().map(\.name) == ["a", "b", "i"])
    #expect(object.containerStatuses(includeInit: false).map(\.name) == ["a", "b"])
  }

  @Test func podListsRunningContainersAndSkipsRestartedEphemeralOnes() throws {
    let object = try pod(
      #"""
      "spec":{"containers":[{"name":"a"},{"name":"b"}],"initContainers":[{"name":"i"}],
      "ephemeralContainers":[{"name":"dbg"}]},
      "status":{"containerStatuses":[{"name":"a","state":{"running":{}}},{"name":"b","state":{"waiting":{}}}],
      "ephemeralContainerStatuses":[{"name":"dbg","state":{"running":{}},"lastState":{"terminated":{}}}]}
      """#)
    #expect(object.runningContainers.map(\.name) == ["a"])
    #expect(object.allContainers.map(\.name) == ["a", "b", "i", "dbg"])
    #expect(object.allContainersWithType.map(\.type) == [.containers, .containers, .initContainers, .ephemeralContainers])
  }

  @Test func podHasIssuesAsTheTypeScriptDecides() throws {
    #expect(try pod(#""status":{}"#).hasIssues)
    #expect(try pod(#""status":{"phase":"Pending"}"#).hasIssues)
    #expect(try !pod(#""status":{"phase":"Succeeded"}"#).hasIssues)
    let crash = #""status":{"phase":"Running","containerStatuses":[{"name":"a","ready":true,"state":{"waiting":{"reason":"CrashLoopBackOff"}}}]}"#
    #expect(try pod(crash).hasIssues)

    let spec = #""spec":{"containers":[{"name":"a"}],"readinessGates":[{"conditionType":"gate"}]},"#
    let ready = #"{"type":"Ready","status":"True"}"#
    #expect(try !pod(spec + #""status":{"phase":"Running","conditions":[\#(ready)]}"#).hasIssues)
    // Not ready: an unready container, a missing gate.
    let unready = #""status":{"phase":"Running","containerStatuses":[{"name":"a","ready":false,"state":{"running":{}}}]}"#
    #expect(try pod(spec + unready).hasIssues)
    let gate = #"{"type":"gate","status":"True"}"#
    let started = #""status":{"phase":"Running","conditions":[\#(gate)],"containerStatuses":[{"name":"a","ready":true}]}"#
    #expect(try !pod(spec + started).hasIssues)
    #expect(try pod(#""spec":{"containers":[{"name":"a"}],"readinessGates":[{"conditionType":"gate"}]},"status":{"phase":"Running","containerStatuses":[{"name":"a","ready":true}]}"#).hasIssues)
  }

  @Test func podSidecarThatIsNotReadyIsAnIssue() throws {
    let object = try pod(
      #"""
      "spec":{"containers":[{"name":"a"}],"initContainers":[{"name":"side","restartPolicy":"Always"}]},
      "status":{"phase":"Running","containerStatuses":[{"name":"a","ready":true}],
      "initContainerStatuses":[{"name":"side","ready":false,"state":{"running":{}}}]}
      """#)
    #expect(object.hasIssues)
  }

  @Test func podFormatsProbes() throws {
    let object = try pod(
      #"""
      "spec":{"containers":[{"name":"a","ports":[{"name":"http","containerPort":8080}],
      "livenessProbe":{"httpGet":{"path":"/z","port":"http"},"periodSeconds":10,"timeoutSeconds":1,"successThreshold":1,"failureThreshold":3},
      "readinessProbe":{"exec":{"command":["cat","/ok"]}},
      "startupProbe":{"tcpSocket":{"port":5432},"initialDelaySeconds":5}}]}
      """#)
    let container = try #require(object.containers.first)
    #expect(
      object.livenessProbe(container) == [
        "http-get", "http://:8080/z", "delay=0s", "timeout=1s", "period=10s", "#success=1", "#failure=3",
      ])
    #expect(
      object.readinessProbe(container) == [
        "exec [cat /ok]", "delay=0s", "timeout=0s", "period=0s", "#success=0", "#failure=0",
      ])
    #expect(object.startupProbe(container).prefix(2) == ["tcp-socket :5432", "delay=5s"])
    var bare = container
    bare.livenessProbe = nil
    #expect(object.livenessProbe(bare) == [])
  }

  @Test func podReadsVolumesAndSelectors() throws {
    let object = try pod(
      #"""
      "spec":{"volumes":[{"name":"s","secret":{"secretName":"creds"}},{"name":"c","persistentVolumeClaim":{"claimName":"data"}},
      {"name":"e","emptyDir":{}}],"nodeSelector":{"kubernetes.io/os":"linux","disk":"ssd"}},
      "status":{"podIPs":[{"ip":"10.0.0.1"},{"ip":"fd00::1"}],"qosClass":"Burstable"}
      """#)
    #expect(object.secrets == ["creds"])
    #expect(object.volumes.map(\.kind) == ["secret", "persistentVolumeClaim", "emptyDir"])
    #expect(object.nodeSelectors == ["disk: ssd", "kubernetes.io/os: linux"])
    #expect(object.selectedNodeOs == "linux")
    #expect(object.ips == ["10.0.0.1", "fd00::1"])
    #expect(object.qosClass == "Burstable")
    #expect(object.affinityNumber == 0)
    #expect(try pod(#""spec":{"affinity":{"nodeAffinity":{},"podAntiAffinity":{}}}"#).affinityNumber == 2)

    let claim = try decode(PersistentVolumeClaim.self, #"{"metadata":{"name":"data","namespace":"ns"}}"#)
    let other = try decode(Pod.self, #"{"metadata":{"name":"q","namespace":"other"},"spec":{"volumes":[{"name":"c","persistentVolumeClaim":{"claimName":"data"}}]}}"#)
    #expect(claim.pods(in: [object, other]).map(\.name) == ["p"])
  }

  @Test func nodeRolesConditionsAndCapacity() throws {
    let node = try decode(
      Node.self,
      #"""
      {"metadata":{"name":"n","labels":{"node-role.kubernetes.io/control-plane":"","node-role.kubernetes.io//worker":"","kubernetes.io/role":"edge","kubernetes.io/os":"linux"}},
      "spec":{"unschedulable":true,"taints":[{"key":"a","value":"b","effect":"NoSchedule"},{"key":"c","effect":"NoExecute"}]},
      "status":{"capacity":{"cpu":"2","memory":"4Gi"},
      "conditions":[{"type":"Ready","status":"False"},{"type":"MemoryPressure","status":"True"},{"type":"DiskPressure","status":"False"}],
      "addresses":[{"type":"InternalIP","address":"10.0.0.2"},{"type":"Hostname","address":"n"}],
      "nodeInfo":{"kubeletVersion":"v1.30.0","operatingSystem":"linux"}}}
      """#)
    #expect(node.roleLabelItems == ["worker", "control-plane", "edge"])
    #expect(node.isMasterNode)
    #expect(node.roleLabels == "worker, control-plane, edge")
    #expect(node.conditions.map(\.type) == ["SchedulingDisabled", "Ready", "MemoryPressure", "DiskPressure"])
    #expect(node.activeConditions.map(\.type) == ["SchedulingDisabled", "MemoryPressure"])
    #expect(node.warningConditions.map(\.type) == ["Ready", "MemoryPressure"])
    #expect(node.conditionText == "MemoryPressure")
    #expect(node.taints.map(\.formatted) == ["a=b:NoSchedule", "c:NoExecute"])
    #expect(node.cpuCapacity == 2)
    #expect(node.memoryCapacity == 4_294_967_296)
    #expect(node.internalIP == "10.0.0.2")
    #expect(node.externalIP == nil)
    #expect(node.kubeletVersion == "v1.30.0")
    #expect(node.kernelVersion == "<unknown>")
    #expect(node.operatingSystem == "linux")

    let bare = try decode(Node.self, #"{"metadata":{"name":"n"}}"#)
    #expect(!bare.isMasterNode)
    #expect(bare.cpuCapacity == 0)
    #expect(bare.operatingSystem == "linux")
  }

  @Test func namespaceStatusAndHierarchy() throws {
    let deleting = try decode(
      Namespace.self,
      #"{"metadata":{"name":"a","deletionTimestamp":"2026-01-01T00:00:00Z","finalizers":["f"]},"status":{"phase":"Terminating"}}"#)
    #expect(deleting.phase == "Finalizing")
    #expect(try decode(Namespace.self, #"{"metadata":{"name":"a"}}"#).phase == "-")

    let child = try decode(
      Namespace.self,
      #"{"metadata":{"name":"c","labels":{"p.tree.hnc.x-k8s.io/depth":"1","hnc.x-k8s.io/included-namespace":"true"},"annotations":{"hnc.x-k8s.io/subnamespace-of":"p"}}}"#
    )
    #expect(child.isChild(of: "p") && !child.isChild(of: "q"))
    #expect(child.isSubnamespace && child.isControlledByHNC)
  }

  @Test func serviceAddressesPortsAndStatus() throws {
    let service = try decode(
      Service.self,
      #"""
      {"metadata":{"name":"s","namespace":"ns"},"spec":{"type":"LoadBalancer","selector":{"b":"2","a":"1"},
      "ports":[{"port":80,"targetPort":8080,"protocol":"TCP"},{"port":443,"targetPort":443,"protocol":"TCP"},
      {"port":81,"nodePort":30081,"targetPort":81,"protocol":"UDP"}]},"status":{"loadBalancer":{"ingress":[]}}}
      """#)
    #expect(service.ports.map(\.summary) == ["80:8080/TCP", "443/TCP", "81:30081/UDP"])
    #expect(service.selector == ["a=1", "b=2"])
    #expect(service.externalIPs == [])
    #expect(!service.isActive && service.statusText == "Pending")

    let ready = try decode(
      Service.self,
      #"{"metadata":{"name":"s"},"spec":{"type":"LoadBalancer"},"status":{"loadBalancer":{"ingress":[{"hostname":"lb.example"},{"ip":"1.2.3.4"}]}}}"#)
    #expect(ready.externalIPs == ["lb.example", "1.2.3.4"])
    #expect(ready.isActive)
    #expect(try decode(Service.self, #"{"metadata":{"name":"s"}}"#).type == "-")
    #expect(try decode(Service.self, #"{"metadata":{"name":"s"},"spec":{"externalIPs":["9.9.9.9"]}}"#).externalIPs == ["9.9.9.9"])
  }

  @Test func endpointsFormatAddressesTimesPorts() throws {
    let endpoints = try decode(
      Endpoints.self,
      #"{"metadata":{"name":"e"},"subsets":[{"addresses":[{"ip":"10.0.0.1"},{"ip":"fd00::1"}],"ports":[{"port":80},{"port":81}]}]}"#)
    #expect(endpoints.summary == "10.0.0.1:80, 10.0.0.1:81, [fd00::1]:80, [fd00::1]:81")
    #expect(try decode(Endpoints.self, #"{"metadata":{"name":"e"}}"#).summary == "<none>")
  }

  @Test func storageAndWorkloadHelpers() throws {
    let volume = try decode(
      PersistentVolume.self,
      #"{"metadata":{"name":"v"},"spec":{"capacity":{"storage":"2Gi"},"claimRef":{"name":"c"},"storageClassName":"fast"}}"#)
    #expect(volume.capacity == "2Gi" && volume.capacityBytes == 2_147_483_648)
    #expect(volume.claimRefName == "c" && volume.storageClassName == "fast" && volume.phase == "-")
    #expect(try decode(PersistentVolume.self, #"{"metadata":{"name":"v"}}"#).capacityBytes == 0)

    let claim = try decode(
      PersistentVolumeClaim.self,
      #"{"metadata":{"name":"c"},"spec":{"resources":{"requests":{"storage":"1Gi"}},"selector":{"matchLabels":{"b":"2","a":"1"}}}}"#)
    #expect(claim.storage == "1Gi" && claim.matchLabels == ["a:1", "b:2"] && claim.phase == "-")

    let limits = try decode(
      LimitRange.self,
      #"{"metadata":{"name":"l"},"spec":{"limits":[{"type":"Container"},{"type":"Pod"},{"type":"PersistentVolumeClaim"},{"type":"Container"}]}}"#)
    #expect(limits.containerLimits.count == 2 && limits.podLimits.count == 1 && limits.pvcLimits.count == 1)

    let controller = try decode(
      ReplicationController.self,
      #"{"metadata":{"name":"r"},"spec":{"replicas":3,"selector":{"app":"x"}},"status":{"replicas":2}}"#)
    #expect(controller.desiredReplicas == 3 && controller.replicas == 2 && controller.selectorLabels == ["app=x"])
    #expect(controller.minReadySeconds == 0 && controller.availableReplicas == nil)
  }

  @Test func configurationHelpers() throws {
    let map = try decode(ConfigMap.self, #"{"metadata":{"name":"c"},"data":{"b":"1","a":"2"}}"#)
    #expect(map.keys == ["a", "b"])
    let secret = try decode(Secret.self, #"{"metadata":{"name":"s"},"type":"Opaque","data":{"token":"dA=="}}"#)
    #expect(secret.token == "dA==" && secret.keys == ["token"] && secret.type == SecretType.opaque)
    let account = try decode(ServiceAccount.self, #"{"metadata":{"name":"a"},"secrets":[{"name":"s"}]}"#)
    #expect(account.secrets?.first?.name == "s")
    let quota = try decode(
      ResourceQuota.self,
      #"{"metadata":{"name":"q"},"spec":{"scopeSelector":{"matchExpressions":[{"operator":"In","scopeName":"PriorityClass","values":["high"]}]}}}"#)
    #expect(quota.scopeSelector.map(\.scopeName) == ["PriorityClass"])
    let component = try decode(
      ComponentStatus.self,
      #"{"metadata":{"name":"c"},"conditions":[{"type":"Healthy","status":"True"},{"type":"x","status":"False"}]}"#)
    #expect(component.truthyConditions.map(\.type) == ["Healthy"])
  }

  @Test func eventSourceCountAndWarning() throws {
    let event = try decode(
      KubeEvent.self,
      #"{"metadata":{"name":"e"},"type":"Warning","source":{"component":"kubelet","host":"n1"},"series":{"count":7}}"#)
    #expect(event.isWarning && event.sourceText == "kubelet n1" && event.totalCount == 7)
    let reporter = try decode(KubeEvent.self, #"{"metadata":{"name":"e"},"reportingComponent":"ctl","count":2,"series":{"count":7}}"#)
    #expect(reporter.sourceText == "ctl" && reporter.totalCount == 2 && !reporter.isWarning)
    #expect(try decode(KubeEvent.self, #"{"metadata":{"name":"e"}}"#).sourceText == "<unknown>")
  }

  @Test func decodesWhatTheStoreSendsInAList() throws {
    let list = #"{"kind":"PodList","apiVersion":"v1","metadata":{"resourceVersion":"9"},"items":[{"metadata":{"name":"a"}}]}"#
    struct List: Decodable { var items: [Pod] }
    #expect(try JSONDecoder().decode(List.self, from: Data(list.utf8)).items.first?.name == "a")
  }

  @Test func keysComeInJavaScriptPropertyOrder() throws {
    // Integer-like keys first, in numeric order; then the others in byte order.
    let map = ["10": 0, "2": 0, "1": 0, "b": 0, "B": 0, "a": 0, "01": 0, "0": 0, "4294967294": 0, "4294967295": 0, "-1": 0, "é": 0, "z": 0]
    #expect(JSKeyOrder.keys(map) == ["0", "1", "2", "10", "4294967294", "-1", "01", "4294967295", "B", "a", "b", "z", "é"])
    #expect(JSKeyOrder.entries(["9": "x", "10": "y"]).map(\.key) == ["9", "10"])

    let configMap = try decode(ConfigMap.self, #"{"metadata":{"name":"c","labels":{"10":"a","9":"b","app":"c"}},"data":{"1":"","10":"","2":"","a":""}}"#)
    #expect(configMap.keys == ["1", "2", "10", "a"])
    #expect(configMap.labelStrings == ["9=b", "10=a", "app=c"])
    let secret = try decode(Secret.self, #"{"metadata":{"name":"s"},"data":{"b":"","2":"","10":""}}"#)
    #expect(secret.keys == ["2", "10", "b"])
    let pod = try decode(Pod.self, #"{"metadata":{"name":"p"},"spec":{"nodeSelector":{"10":"x","9":"y"}}}"#)
    #expect(pod.nodeSelectors == ["9: y", "10: x"])
    let selector = try JSONDecoder().decode(LabelSelector.self, from: Data(#"{"matchLabels":{"10":"x","9":"y"}}"#.utf8))
    #expect(selector.matchLabelStrings == ["9:y", "10:x"])
  }
}
