/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import SidecarClient
import Testing

@testable import AppFeatures

@Suite struct ConfigSupportTests {
  @Test func decodesBase64LikeTheElectronUtility() {
    #expect(ConfigBase64.decode("YWRtaW4=") == "admin")
    #expect(ConfigBase64.decode("YWRtaW4") == "admin")
    #expect(ConfigBase64.decode("") == "")
    #expect(ConfigBase64.decode("not base64!") == nil)
    #expect(ConfigBase64.decode("YQ=") == nil)
    #expect(ConfigBase64.decode("gP8=") == nil)
    #expect(ConfigBase64.encode("héllo") == "aMOpbGxv")
  }

  @Test func convertsMetricUnitsAsTheUtility() {
    #expect(ConfigMetricUnits.number("10") == 10)
    #expect(ConfigMetricUnits.number("2k") == 2000)
    #expect(ConfigMetricUnits.number("3m") == 3_000_000)
    #expect(ConfigMetricUnits.number("1.5K") == 1500)
    #expect(ConfigMetricUnits.number("x") == nil)
  }

  @Test func writesStartCaseAsLodash() {
    #expect(ConfigText.startCase("cpu") == "Cpu")
    #expect(ConfigText.startCase("ephemeral-storage") == "Ephemeral Storage")
    #expect(ConfigText.startCase("maxAllowed") == "Max Allowed")
    #expect(ConfigText.startCase("hugepages-2Mi") == "Hugepages 2 Mi")
  }

  @Test func writesNumbersAsJavaScript() {
    #expect(ConfigText.number(80) == "80")
    #expect(ConfigText.number(12.5) == "12.5")
  }
}

@MainActor
@Suite struct ResourceQuotaDetailsTests {
  private func quota(hard: String, used: String) -> ResourceQuota {
    ConfigFixtures.object(
      #"{"metadata":{"name":"q","namespace":"team"},"spec":{"scopeSelector":{"matchExpressions":[{"operator":"In","scopeName":"PriorityClass","values":["high","low"]}]}},"status":{"hard":\#(hard),"used":\#(used)}}"#
    )
  }

  @Test func showsTheUsedAndHardValuesWithTheUsage() {
    let quota = quota(
      hard: #"{"requests.cpu":"2","requests.memory":"1Gi","count/pods":"10"}"#,
      used: #"{"requests.cpu":"500m","requests.memory":"512Mi","count/pods":"4"}"#)
    let usages = QuotaUsage.usages(of: quota)
    #expect(usages.map(\.name) == ["count/pods", "requests.cpu", "requests.memory"])
    #expect(usages.map(\.valueText) == ["4 / 10", "500m / 2", "512Mi / 1Gi"])
    #expect(usages.map(\.percent) == [40, 25, 50])
    #expect(usages[1].tooltip == "Set: 2. Usage: 25%")
  }

  @Test func countsAMissingUsedValueAsZero() {
    let usages = QuotaUsage.usages(of: quota(hard: #"{"count/pods":"10"}"#, used: "{}"))
    #expect(usages[0].current == "0")
    #expect(usages[0].percent == 0)
  }

  @Test func treatsAMaximumOfZeroAsFullyUsed() {
    let usages = QuotaUsage.usages(of: quota(hard: #"{"count/pods":"0"}"#, used: #"{"count/pods":"0"}"#))
    #expect(usages[0].percent == 100)
  }

  @Test func showsTheTextOnlyForAValueThatIsNotANumber() {
    let usages = QuotaUsage.usages(of: quota(hard: #"{"requests.cpu":"many"}"#, used: #"{"requests.cpu":"1"}"#))
    #expect(usages[0].valueText == "1 / many")
    #expect(usages[0].percent == nil)
    #expect(usages[0].tooltip == nil)
  }

  @Test func roundsTheUsageToTwoDecimals() {
    let usages = QuotaUsage.usages(of: quota(hard: #"{"count/pods":"3"}"#, used: #"{"count/pods":"1"}"#))
    #expect(usages[0].tooltip == "Set: 3. Usage: 33.33%")
  }

  @Test func listsTheScopeSelector() {
    let quota = quota(hard: "{}", used: "{}")
    #expect(quota.scopeSelector.count == 1)
    #expect(quota.scopeSelector[0].scopeName == "PriorityClass")
    #expect((quota.scopeSelector[0].values ?? []).joined(separator: ", ") == "high, low")
  }
}

@MainActor
@Suite struct LimitRangeDetailsTests {
  private func range() -> LimitRange {
    ConfigFixtures.object(
      #"""
      {"metadata":{"name":"lr","namespace":"team"},"spec":{"limits":[
        {"type":"Container","min":{"cpu":"100m"},"max":{"cpu":"2","memory":"1Gi"},"default":{"cpu":"500m"},"defaultRequest":{"cpu":"200m"},"maxLimitRequestRatio":{"memory":"4"}},
        {"type":"Pod","max":{"cpu":"4"}},
        {"type":"PersistentVolumeClaim","min":{"storage":"1Gi"},"max":{"storage":"10Gi"}}
      ]}}
      """#)
  }

  @Test func showsTheContainerPodAndClaimLimits() {
    let sections = LimitSection.sections(of: range())
    #expect(sections.map(\.title) == ["Container Limits", "Pod Limits", "Persistent Volume Claim Limits"])
    #expect(sections[0].rows.map(\.resource) == ["cpu", "memory", "ephemeral-storage"])
    #expect(sections[2].rows.map(\.resource) == ["storage"])
  }

  @Test func listsThePartsInTheOrderOfTheDetails() {
    let rows = LimitSection.sections(of: range())[0].rows
    #expect(rows[0].badges == ["min:100m", "max:2", "default:500m", "defaultRequest:200m"])
    #expect(rows[1].badges == ["max:1Gi", "maxLimitRequestRatio:4"])
    #expect(rows[2].badges.isEmpty)
    #expect(LimitSection.sections(of: range())[2].rows[0].badges == ["min:1Gi", "max:10Gi"])
  }

  @Test func leavesOutTheSectionsTheRangeDoesNotHave() {
    let range: LimitRange = ConfigFixtures.object(
      #"{"metadata":{"name":"lr"},"spec":{"limits":[{"type":"Pod","max":{"cpu":"1"}}]}}"#)
    #expect(LimitSection.sections(of: range).map(\.title) == ["Pod Limits"])
    let empty: LimitRange = ConfigFixtures.object(#"{"metadata":{"name":"lr"}}"#)
    #expect(LimitSection.sections(of: empty).isEmpty)
  }
}

@MainActor
@Suite struct HorizontalPodAutoscalerDetailsTests {
  private func hpa(_ json: String) -> HorizontalPodAutoscaler {
    ConfigFixtures.object(#"{"metadata":{"name":"web","namespace":"default"},\#(json)}"#)
  }

  private var v2: HorizontalPodAutoscaler {
    hpa(
      #"""
      "spec":{"scaleTargetRef":{"kind":"Deployment","name":"web","apiVersion":"apps/v1"},"minReplicas":2,"maxReplicas":8,"metrics":[
        {"type":"Resource","resource":{"name":"cpu","target":{"type":"Utilization","averageUtilization":70}}},
        {"type":"Pods","pods":{"metric":{"name":"packets"},"target":{"type":"AverageValue","averageValue":"1k"}}},
        {"type":"Object","object":{"metric":{"name":"requests"},"describedObject":{"kind":"Ingress","name":"main","apiVersion":"networking.k8s.io/v1"},"target":{"type":"Value","value":"2k"}}},
        {"type":"External","external":{"metric":{"name":"queue","selector":{"matchLabels":{"q":"a"}}},"target":{"type":"AverageValue","averageValue":"30"}}}
      ]},
      "status":{"currentReplicas":3,"currentMetrics":[
        {"type":"Resource","resource":{"name":"cpu","current":{"averageUtilization":45}}},
        {"type":"Pods","pods":{"metric":{"name":"packets"},"current":{"averageValue":"900"}}},
        {"type":"Object","object":{"metric":{"name":"requests"},"current":{"value":"1500"}}},
        {"type":"External","external":{"metric":{"name":"queue"},"current":{"value":"12"}}}
      ]}
      """#)
  }

  @Test func formatsTheCurrentAndTargetOfEachMetric() {
    #expect(HPAMetrics.values(of: v2) == ["45% / 70%", "900 / 1k", "1500 / 2k", "12 / 30 (avg)"])
  }

  @Test func showsUnknownForAMetricWithoutAValue() {
    let hpa = hpa(
      #""spec":{"metrics":[{"type":"Resource","resource":{"name":"cpu","target":{"averageUtilization":50}}}]}"#)
    #expect(HPAMetrics.values(of: hpa) == ["unknown / 50%"])
  }

  @Test func readsTheVersionOneMetricFields() {
    let hpa = hpa(
      #"""
      "spec":{"metrics":[{"type":"Resource","resource":{"name":"memory","targetAverageValue":"100Mi"}}]},
      "status":{"currentMetrics":[{"type":"Resource","resource":{"name":"memory","currentAverageValue":"80Mi"}}]}
      """#)
    #expect(HPAMetrics.values(of: hpa) == ["80Mi / 100Mi"])
  }

  @Test func readsTheCpuUtilizationOfAVersionOneAutoscaler() {
    let hpa = hpa(
      #""spec":{"targetCPUUtilizationPercentage":80},"status":{"currentCPUUtilizationPercentage":35}"#)
    #expect(HPAMetrics.values(of: hpa) == ["35% / 80%"])
    let unknown = self.hpa(#""spec":{"targetCPUUtilizationPercentage":80}"#)
    #expect(HPAMetrics.values(of: unknown) == ["unknown / 80%"])
    #expect(HPAMetrics.rows(of: hpa).map(\.name) == ["CPU Utilization percentage"])
  }

  @Test func theMetricsColumnShowsTheFirstMetricAndHowManyMoreThereAre() {
    #expect(HPAMetrics.target(of: v2) == "45% / 70% +3 more...")
    let one = hpa(#""spec":{"metrics":[{"type":"Pods","pods":{"metric":{"name":"p"},"target":{"averageValue":"5"}}}]}"#)
    #expect(HPAMetrics.target(of: one) == "unknown / 5 ")
    #expect(HPAMetrics.target(of: hpa(#""spec":{}"#)) == "--")
  }

  @Test func namesEachMetricInTheDetails() {
    let rows = HPAMetrics.rows(of: v2)
    #expect(
      rows.map(\.name) == [
        "Resource cpu on Pods", "packets on Pods", "requests", "queue on {\"matchLabels\":{\"q\":\"a\"}}",
      ])
    #expect(rows[2].target == HPAMetrics.Row.Target(kind: "Ingress", name: "main", apiVersion: "networking.k8s.io/v1"))
    #expect(rows[2].title == "requests on Ingress/main")
    #expect(rows.map(\.values) == ["45% / 70%", "900 / 1k", "1500 / 2k", "12 / 30 (avg)"])
  }

  @Test func readsTheNameOfAMetricFromBothVersions() {
    let v1: HPAMetric = ConfigFixtures.object(#"{"type":"Pods","pods":{"metricName":"old"}}"#)
    let v2: HPAMetric = ConfigFixtures.object(#"{"type":"Pods","pods":{"metric":{"name":"new"}}}"#)
    #expect(HPAMetrics.name(v1) == "old")
    #expect(HPAMetrics.name(v2) == "new")
    #expect(HPAMetrics.name(nil) == nil)
  }

  @Test func showsTheReplicasAndTheLimits() {
    #expect(v2.minPods == 2)
    #expect(v2.maxPods == 8)
    #expect(v2.replicas == 3)
  }
}

@MainActor
@Suite struct ConditionsTests {
  private func conditions() -> [KubeCondition] {
    [
      KubeCondition(
        type: "AbleToScale", status: "True", reason: "Ready", message: "ok", lastTransitionTime: "2026-01-01T10:00:00Z"),
      KubeCondition(
        type: "ScalingActive", status: "False", reason: "Failed", lastTransitionTime: "2026-01-02T10:00:00Z"),
      KubeCondition(type: "ScalingLimited", status: "True", lastTransitionTime: "2026-01-02T10:00:00Z"),
      KubeCondition(type: "Ready", status: "False", lastTransitionTime: "2026-01-01T10:00:00Z"),
    ]
  }

  @Test func sortsTheNewestFirstThenByPriority() {
    let sorted = ConfigConditions.sorted(conditions())
    #expect(sorted.map(\.type) == ["ScalingActive", "ScalingLimited", "Ready", "AbleToScale"])
  }

  @Test func theListKeepsTheTrueConditionsAndReadyWithReadyFirst() {
    let items = ConfigConditions.listItems(conditions())
    #expect(items.map(\.name) == ["NotReady", "ScalingLimited", "AbleToScale"])
    #expect(items.map(\.tone) == [.error, .softError, .ok])
  }

  @Test func theTooltipListsTheFieldsByName() {
    let condition = KubeCondition(
      type: "Ready", status: "True", reason: "Up", message: "all good", lastTransitionTime: "2026-01-01T10:00:00Z")
    let lines = ConfigConditions.tooltip(condition, now: Date(timeIntervalSince1970: 1_767_261_600 + 300)).split(
      separator: "\n")
    #expect(lines.count == 5)
    #expect(lines[0].hasPrefix("LastTransitionTime: 5m ago ("))
    #expect(lines.dropFirst() == ["Message: all good", "Reason: Up", "Status: True", "Type: Ready"])
  }
}

@MainActor
@Suite struct VerticalPodAutoscalerDetailsTests {
  private func vpa(_ json: String) -> VerticalPodAutoscaler {
    ConfigFixtures.object(#"{"metadata":{"name":"v","namespace":"default"},\#(json)}"#)
  }

  @Test func theModeIsAutoUnlessThePolicyNamesAnother() {
    #expect(vpa(#""spec":{}"#).mode == "Auto")
    #expect(vpa(#""spec":{"updatePolicy":{"updateMode":"Off"}}"#).mode == "Off")
  }

  @Test func theRecommenderIsTheFirstOrDefault() {
    #expect(VPADetails.recommender(of: vpa(#""spec":{}"#)) == "default")
    #expect(VPADetails.recommender(of: vpa(#""spec":{"recommenders":[{"name":"custom"}]}"#)) == "custom")
  }

  @Test func listsTheRecommendationsOfEachContainer() {
    let vpa = vpa(
      #"""
      "status":{"recommendation":{"containerRecommendations":[
        {"containerName":"app","target":{"cpu":"250m","memory":"256Mi"},"lowerBound":{"cpu":"100m"},"uncappedTarget":{"cpu":"300m"}},
        {"target":{"cpu":"1"}}
      ]}}
      """#)
    let items = VPADetails.recommendations(of: vpa)
    #expect(items.map(\.title) == ["Container Recommendation for app", "Container Recommendation for <unknown>"])
    #expect(items[0].resources.map(\.title) == ["target", "lowerBound", "uncappedTarget"])
    #expect(items[0].resources[0].rows.map(\.name) == ["Cpu", "Memory"])
    #expect(items[0].resources[0].rows.map(\.value) == ["250m", "256Mi"])
    #expect(items[1].resources.map(\.title) == ["target"])
  }

  @Test func listsThePoliciesOfEachContainerWithTheirDefaults() {
    let vpa = vpa(
      #"""
      "spec":{"resourcePolicy":{"containerPolicies":[
        {"containerName":"app","mode":"Off","minAllowed":{"cpu":"50m"},"controlledResources":["cpu"],"controlledValues":"RequestsOnly"},
        {"containerName":"*"}
      ]}}
      """#)
    let policies = VPADetails.policies(of: vpa)
    #expect(policies[0].title == "Container Policy for app")
    #expect(policies[0].mode == "Off")
    #expect(policies[0].resources.map(\.title) == ["minAllowed"])
    #expect(policies[0].controlledResources == "cpu")
    #expect(policies[0].controlledValues == "RequestsOnly")
    #expect(policies[1].mode == "Auto")
    #expect(policies[1].controlledResources == "cpu, memory")
    #expect(policies[1].controlledValues == "RequestsAndLimits")
  }
}

@MainActor
@Suite struct ClassDetailsTests {
  @Test func showsThePriorityClass() {
    let value: PriorityClass = ConfigFixtures.object(
      #"{"metadata":{"name":"high"},"value":1000,"globalDefault":true,"description":"Important"}"#)
    #expect(value.description == "Important")
    #expect(ConfigText.text(value.value) == "1000")
    #expect(value.globalDefaultFlag == "true")
  }

  @Test func showsTheRuntimeClass() {
    let runtime: RuntimeClass = ConfigFixtures.object(
      #"""
      {"metadata":{"name":"gvisor"},"handler":"runsc","overhead":{"podFixed":{"cpu":"250m","memory":"160Mi"}},
       "scheduling":{"nodeSelector":{"sandbox":"true"},"tolerations":[
         {"key":"b","operator":"Exists","effect":"NoSchedule"},
         {"key":"a","operator":"Equal","value":"x","effect":"NoExecute","tolerationSeconds":30}]}}
      """#)
    #expect(runtime.handler == "runsc")
    #expect(runtime.podFixed == "cpu: 250m, memory: 160Mi")
    #expect(runtime.nodeSelectors == ["sandbox: true"])
    #expect(runtime.tolerations.count == 2)
  }

  @Test func sortsTheTolerationsByAColumn() {
    let tolerations: [Toleration] = [
      ConfigFixtures.object(#"{"key":"b","operator":"Exists","effect":"NoSchedule"}"#),
      ConfigFixtures.object(#"{"key":"a","operator":"Equal","effect":"NoExecute","tolerationSeconds":30}"#),
      ConfigFixtures.object(#"{"key":"c","tolerationSeconds":5}"#),
    ]
    func keys(_ sort: ListSortParams) -> [String] {
      TolerationColumn.sorted(tolerations, by: sort).map { $0.key ?? "" }
    }
    #expect(keys(ListSortParams()) == ["b", "a", "c"])
    #expect(keys(ListSortParams(sortBy: "key", orderBy: .asc)) == ["a", "b", "c"])
    #expect(keys(ListSortParams(sortBy: "key", orderBy: .desc)) == ["c", "b", "a"])
    #expect(keys(ListSortParams(sortBy: "seconds", orderBy: .asc)) == ["b", "c", "a"])
    // `Value` has no sort callback in the Electron table.
    #expect(keys(ListSortParams(sortBy: "value", orderBy: .asc)) == ["b", "a", "c"])
    #expect(TolerationColumn.allCases.map(\.title) == ["Key", "Operator", "Value", "Effect", "Seconds"])
  }

  @Test func showsTheLease() {
    let lease: Lease = ConfigFixtures.object(
      #"""
      {"metadata":{"name":"l","namespace":"kube-system"},"spec":{"holderIdentity":"node-1","leaseDurationSeconds":15,"leaseTransitions":3,"renewTime":"2026-01-01T10:00:00.000000Z"}}
      """#)
    #expect(lease.holderIdentity == "node-1")
    #expect(lease.spec?.leaseDurationSeconds == 15)
    #expect(lease.spec?.leaseTransitions == 3)
    #expect(lease.acquireTime.isEmpty)
    #expect(lease.renewTime == "2026-01-01T10:00:00.000000Z")
  }

  @Test func showsThePodDisruptionBudget() {
    let budget: PodDisruptionBudget = ConfigFixtures.object(
      #"""
      {"metadata":{"name":"b","namespace":"default"},"spec":{"minAvailable":"50%","selector":{"matchLabels":{"app":"web"}}},
       "status":{"currentHealthy":3,"desiredHealthy":2,"conditions":[{"type":"DisruptionAllowed","status":"True"}]}}
      """#)
    #expect(budget.selectors == ["app=web"])
    #expect(budget.minAvailable == "50%")
    #expect(budget.maxUnavailable == "N/A")
    #expect(budget.currentHealthy == 3)
    #expect(budget.desiredHealthy == 2)
  }
}

@MainActor
@Suite struct WebhookDetailsTests {
  private func webhook() -> Webhook {
    ConfigFixtures.object(
      #"""
      {"name":"validate.example.com","clientConfig":{"service":{"name":"hook","namespace":"hooks","path":"/v"}},
       "matchPolicy":"Equivalent","failurePolicy":"Fail","admissionReviewVersions":["v1","v1beta1"],"sideEffects":"None","timeoutSeconds":10,
       "namespaceSelector":{"matchLabels":{"env":"prod"},"matchExpressions":[{"key":"team","operator":"In","values":["a","b"]}]},
       "objectSelector":{},
       "rules":[{"apiGroups":["","apps"],"apiVersions":["v1"],"operations":["CREATE","UPDATE"],"resources":["pods"],"scope":"Namespaced"}]}
      """#)
  }

  @Test func showsTheServiceOfTheClientConfig() {
    #expect(WebhookDetails(webhook()).clientConfig == ["Name: hook", "Namespace: hooks"])
    let url: Webhook = ConfigFixtures.object(#"{"name":"x","clientConfig":{"url":"https://example.com"}}"#)
    #expect(WebhookDetails(url).clientConfig.isEmpty)
  }

  @Test func showsThePoliciesAndTheVersions() {
    let details = WebhookDetails(webhook())
    #expect(details.matchPolicy == "Equivalent")
    #expect(details.failurePolicy == "Fail")
    #expect(details.admissionReviewVersions == "v1, v1beta1")
    #expect(details.sideEffects == "None")
    #expect(details.timeoutSeconds == "10")
    #expect(details.reinvocationPolicy == nil)
    let mutating: Webhook = ConfigFixtures.object(#"{"name":"x","reinvocationPolicy":"IfNeeded"}"#)
    #expect(WebhookDetails(mutating).reinvocationPolicy == "IfNeeded")
  }

  @Test func showsTheSelectors() {
    let details = WebhookDetails(webhook())
    #expect(details.namespaceSelector?.expressions == [["Key: team", "Operator: In", "Values: a, b"]])
    #expect(details.namespaceSelector?.labels == ["env=prod"])
    #expect(details.objectSelector == WebhookDetails.Selector(expressions: [], labels: nil))
    #expect(WebhookDetails(mutatingWithoutSelectors).objectSelector == nil)
  }

  private var mutatingWithoutSelectors: Webhook { ConfigFixtures.object(#"{"name":"x"}"#) }

  @Test func showsTheRulesWithCoreForTheEmptyApiGroup() {
    #expect(
      WebhookDetails(webhook()).rules == [
        [
          "API Groups: core, apps", "API Versions: v1", "Operations: CREATE, UPDATE", "Resources: pods",
          "Scope: Namespaced",
        ]
      ])
  }

  @Test func theListCountsTheWebhooks() {
    let config: ValidatingWebhookConfiguration = ConfigFixtures.object(
      #"{"apiVersion":"admissionregistration.k8s.io/v1","metadata":{"name":"c"},"webhooks":[{"name":"a"}]}"#)
    #expect(config.webhooks?.count == 1)
    #expect(config.apiVersion == "admissionregistration.k8s.io/v1")
  }
}

@MainActor
@Suite struct AdmissionPolicyDetailsTests {
  @Test func joinsTheParamKind() {
    let full: ParamKind = ConfigFixtures.object(#"{"apiVersion":"v1","kind":"ConfigMap"}"#)
    let bare: ParamKind = ConfigFixtures.object(#"{"kind":"ConfigMap"}"#)
    #expect(AdmissionPolicyDetails.paramKind(full) == "v1/ConfigMap")
    #expect(AdmissionPolicyDetails.paramKind(bare) == "ConfigMap")
    #expect(AdmissionPolicyDetails.paramKind(nil) == nil)
  }

  @Test func formatsTheSelectorRequirements() {
    let selector: LabelSelector = ConfigFixtures.object(
      #"""
      {"matchLabels":{"env":"prod"},"matchExpressions":[
        {"key":"a","operator":"In","values":["1","2"]},{"key":"b","operator":"NotIn","values":["3"]},
        {"key":"c","operator":"Exists"},{"key":"d","operator":"DoesNotExist"}]}
      """#)
    #expect(AdmissionPolicyDetails.selector(selector) == ["env=prod", "a in (1, 2)", "b notin (3)", "c", "!d"])
    #expect(AdmissionPolicyDetails.selector(ConfigFixtures.object("{}") as LabelSelector) == [])
    #expect(AdmissionPolicyDetails.selector(nil) == nil)
  }

  @Test func showsTheResourceRulesWithTheirNames() {
    let policy: ValidatingAdmissionPolicy = ConfigFixtures.object(
      #"""
      {"metadata":{"name":"p"},"spec":{"failurePolicy":"Fail","paramKind":{"apiVersion":"v1","kind":"ConfigMap"},
        "matchConstraints":{"matchPolicy":"Exact","resourceRules":[{"apiGroups":[""],"apiVersions":["v1"],"operations":["*"],"resources":["pods"],"resourceNames":["a","b"]}]},
        "validations":[{"expression":"true","message":"m","reason":"Invalid"}],
        "matchConditions":[{"name":"c","expression":"e"}],"variables":[{"name":"v","expression":"x"}],
        "auditAnnotations":[{"key":"k","valueExpression":"y"}]}}
      """#)
    let rule = policy.matchConstraints?.resourceRules?[0]
    #expect(
      rule.map(ConfigRules.lines) == [
        "API Groups: core", "API Versions: v1", "Operations: *", "Resources: pods", "Resource Names: a, b",
      ])
    #expect(policy.failurePolicy == "Fail")
    #expect(policy.validations.count == 1)
    #expect(policy.matchConditions.map(\.name) == ["c"])
    #expect(policy.variables.map(\.name) == ["v"])
    #expect(policy.auditAnnotations.map(\.key) == ["k"])
  }

  @Test func listsTheExpressionOfAMutation() {
    let apply: Mutation = ConfigFixtures.object(
      #"{"patchType":"ApplyConfiguration","applyConfiguration":{"expression":"Object{}"}}"#)
    let patch: Mutation = ConfigFixtures.object(#"{"patchType":"JSONPatch","jsonPatch":{"expression":"[]"}}"#)
    let bare: Mutation = ConfigFixtures.object(#"{"patchType":"JSONPatch"}"#)
    #expect(MutationDetails.rows(apply).map(\.name) == ["Patch Type", "Expression"])
    #expect(MutationDetails.rows(apply).map(\.value) == ["ApplyConfiguration", "Object{}"])
    #expect(MutationDetails.rows(patch).map(\.value) == ["JSONPatch", "[]"])
    #expect(MutationDetails.rows(bare).count == 1)
  }

  @Test func theBindingsReadThePolicyAndTheActions() {
    let binding: ValidatingAdmissionPolicyBinding = ConfigFixtures.object(
      #"""
      {"metadata":{"name":"b"},"spec":{"policyName":"p","validationActions":["Deny","Warn"],
        "paramRef":{"name":"cfg","namespace":"ns","parameterNotFoundAction":"Allow"},"matchResources":{"namespaceSelector":{}}}}
      """#)
    #expect(binding.policyName == "p")
    #expect(binding.validationActions == ["Deny", "Warn"])
    #expect(binding.paramRef?.parameterNotFoundAction == "Allow")
    #expect(AdmissionPolicyDetails.selector(binding.matchResources?.namespaceSelector) == [])
    let mutating: MutatingAdmissionPolicyBinding = ConfigFixtures.object(
      #"{"metadata":{"name":"m"},"spec":{"policyName":"mp"}}"#)
    #expect(mutating.policyName == "mp")
    #expect(mutating.paramRef == nil)
  }
}

@MainActor
@Suite struct SecretCertificatesTests {
  private static let pem = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----"

  @Test func findsTheCertificateBlocksOfEachKey() {
    let values = [
      "tls.crt": ConfigBase64.encode("\(Self.pem)\ntext\n\(Self.pem)"),
      "tls.key": ConfigBase64.encode("-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----"),
      "plain": ConfigBase64.encode("hello"),
      "broken": "not base64!",
      "empty": "",
    ]
    let blocks = SecretCertificates.blocks(
      keys: ["tls.crt", "tls.key", "plain", "broken", "empty"], values: values)
    #expect(blocks == [SecretCertificateBlocks(key: "tls.crt", pems: [Self.pem, Self.pem])])
  }

  @Test func neverSendsTheValueAroundACertificate() {
    let value = ConfigBase64.encode("secret before\n\(Self.pem)\nsecret after")
    let blocks = SecretCertificates.blocks(keys: ["bundle"], values: ["bundle": value])
    #expect(blocks[0].pems == [Self.pem])
  }

  @Test func readsTheAnswerOfTheChannel() {
    let answer: JSONValue = [
      [
        "key": "tls.crt",
        "certificates": [
          [
            "commonName": "example.com", "organization": "Example", "issuer": "CN=Root", "dnsNames": ["a", "b"],
            "ipAddresses": [], "serialNumber": "0A:1B", "notBefore": 1000, "notAfter": 2000,
          ]
        ],
      ]
    ]
    let result = SecretCertificates.certificates(from: answer)
    #expect(result.count == 1)
    #expect(result[0].key == "tls.crt")
    #expect(result[0].certificates[0].commonName == "example.com")
    #expect(result[0].certificates[0].dnsNames == ["a", "b"])
    #expect(result[0].certificates[0].notAfter == 2000)
    #expect(SecretCertificates.certificates(from: "nothing").isEmpty)
  }

  @Test func titlesACertificateOfAChainWithItsPosition() {
    #expect(SecretCertificates.title(key: "tls.crt", index: 0, count: 1) == "tls.crt")
    #expect(SecretCertificates.title(key: "tls.crt", index: 1, count: 3) == "tls.crt (2/3)")
  }

  @Test func describesTheExpiry() {
    let day = 24.0 * 60 * 60 * 1000
    let now = 1_000_000.0 * day
    let past = SecretCertificates.expiry(notAfter: now - 2 * day, now: now)
    #expect(past.text == "2d ago")
    #expect(past.isExpired)
    #expect(!past.expiresSoon)
    let soon = SecretCertificates.expiry(notAfter: now + 10 * day, now: now)
    #expect(soon.text == "in 10d")
    #expect(soon.expiresSoon)
    let later = SecretCertificates.expiry(notAfter: now + 90 * day, now: now)
    #expect(!later.expiresSoon)
    #expect(!later.isExpired)
  }

  @Test func asksMainToParseOnlyTheBlocks() async throws {
    let messaging = AnsweringMessaging(
      answer: [
        "callWasSuccessful": true,
        "response": [
          [
            "key": "tls.crt",
            "certificates": [
              [
                "issuer": "CN=Root", "dnsNames": [], "ipAddresses": [], "serialNumber": "01", "notBefore": 1,
                "notAfter": 2,
              ]
            ],
          ]
        ],
      ])
    let blocks = [SecretCertificateBlocks(key: "tls.crt", pems: [Self.pem])]
    let certificates = await SecretCertificatesView.load(blocks, messaging: messaging)
    #expect(certificates.map(\.key) == ["tls.crt"])
    let request = try #require(messaging.requests.first)
    #expect(request.channel == "parse-secret-certificates")
    #expect(request.payload == [["key": "tls.crt", "pems": [.string(Self.pem)]]])
  }

  @Test func showsNothingWhenThereIsNoCertificateOrTheRequestFails() async {
    #expect(await SecretCertificatesView.load([], messaging: AnsweringMessaging(answer: .null)).isEmpty)
    let failing = AnsweringMessaging(answer: ["callWasSuccessful": false, "error": "boom"])
    let blocks = [SecretCertificateBlocks(key: "k", pems: [Self.pem])]
    #expect(await SecretCertificatesView.load(blocks, messaging: failing).isEmpty)
    #expect(await SecretCertificatesView.load(blocks, messaging: nil).isEmpty)
  }
}

@MainActor
@Suite struct ConfigListKitTests {
  @Test func theSearchPlaceholderOverridesTheTitle() {
    #expect(ConfigMapsResources.list.searchPrompt == "Search Config Maps...")
    #expect(MutatingAdmissionPoliciesResources.list.searchPrompt == "Search...")
  }
}
