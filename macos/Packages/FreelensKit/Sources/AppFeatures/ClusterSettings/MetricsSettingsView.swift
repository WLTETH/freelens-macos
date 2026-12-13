/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import SwiftUI

private let autoDetectTag = "auto-detect-prometheus"
private let gkeProviderKind = "gke"
private let gmpFrontendDocumentationUrl = "https://cloud.google.com/stackdriver/docs/managed-prometheus/query-api-ui"

/// The Metrics page: the Prometheus provider and its address, the request method, the filesystem
/// mountpoints, and the metrics to hide.
struct MetricsSettingsView: View {
  let context: EntitySettingContext

  @State private var providers: [MetricsProvider] = []
  @State private var loadState = LoadState.loading
  @State private var form: PrometheusFormValues
  @State private var mountpoints: String

  private enum LoadState: Equatable {
    case loading
    case loaded
    case failed
  }

  init(context: EntitySettingContext) {
    self.context = context
    let preferences = context.store.model.preferences(of: context.entity.uid) ?? ClusterPreferences()
    _form = State(initialValue: PrometheusFormValues(saved: preferences.prometheus))
    _mountpoints = State(initialValue: preferences.filesystemMountpoints ?? "")
  }

  private var id: String { context.entity.uid }
  private var preferences: ClusterPreferences { context.store.model.preferences(of: id) ?? ClusterPreferences() }

  /// The provider that is selected: the saved one when main knows it, else auto-detection.
  private var selected: String {
    guard let type = preferences.prometheusProviderType, providers.contains(where: { $0.id == type }) else {
      return autoDetectTag
    }
    return type
  }

  private var canEditAddress: Bool {
    selected != autoDetectTag && (providers.first { $0.id == selected }?.isConfigurable ?? false)
  }

  private var isOpenShift: Bool { selected == "openshift" }
  private var isGke: Bool { selected == gkeProviderKind }

  var body: some View {
    Form {
      providerSection
      if canEditAddress { addressSections }
      requestSections
      hiddenMetricsSection
    }
    .settingsForm()
    .task(id: id) { await loadProviders() }
    .onChange(of: preferences.prometheus) { _, saved in
      // A change from elsewhere replaces what is shown, as the Electron page does.
      form = PrometheusFormValues(saved: saved)
    }
    .onChange(of: preferences.filesystemMountpoints) { _, saved in mountpoints = saved ?? "" }
  }

  private func loadProviders() async {
    loadState = .loading
    do {
      providers = try await context.actions.environment.metricsProviders(id)
      loadState = .loaded
    } catch {
      loadState = .failed
    }
  }

  // MARK: Provider

  private var providerSection: some View {
    SettingSection(title: "Prometheus") {
      switch loadState {
      case .loading:
        ProgressView().controlSize(.small)
      case .failed:
        HStack {
          SettingError(text: "The Prometheus providers did not load.")
          Button("Retry") { Task { await loadProviders() } }
        }
      case .loaded:
        Picker(
          "Prometheus",
          selection: Binding(
            get: { selected },
            set: { context.actions.saveProvider($0 == autoDetectTag ? nil : $0, of: id) })
        ) {
          Text("Auto Detect Prometheus").tag(autoDetectTag)
          ForEach(providers) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .accessibilityIdentifier("cluster-prometheus-settings-input")
        SettingHint(
          "What query format is used to fetch metrics from Prometheus. Select \"OpenShift\" for OpenShift/OKD clusters where Prometheus requires bearer token authentication."
        )
      }
    }
  }

  // MARK: Address

  @ViewBuilder
  private var addressSections: some View {
    SettingSection(title: "Prometheus service address", hint: addressHint) {
      TextField("Prometheus service address", text: $form.path, prompt: Text("<namespace>/<service>:<port>"))
        .labelsHidden()
        .commitOnBlur(saveAddress)
      if isGke {
        Button("Open the Google Cloud documentation") {
          if let url = URL(string: gmpFrontendDocumentationUrl) { context.actions.environment.openLink(url) }
        }
        .buttonStyle(.link)
      }
    }
    SettingSection(
      title: "Prometheus HTTPS requests",
      hint: isOpenShift
        ? "Enable HTTPS for the Kubernetes API service proxy path. Not needed when using a Prometheus ingress/route (the route URL scheme is used instead)."
        : "Externally hosted Prometheus might listen using HTTPS. Usually this is not needed."
    ) {
      Toggle(
        "Use HTTPS for Prometheus requests",
        isOn: Binding(
          get: { form.useHttps },
          set: {
            form.useHttps = $0
            saveAddress()
          }))
    }
    SettingSection(
      title: "Custom path prefix",
      hint:
        "An optional path prefix added to all Prometheus requests. Useful if Prometheus expects e.g. /prometheus to be added to all requests."
    ) {
      TextField("Custom path prefix", text: $form.customPrefix, prompt: Text("/prometheus"))
        .labelsHidden()
        .commitOnBlur(saveAddress)
    }
    if isOpenShift {
      SettingSection(
        title: "Prometheus ingress/route",
        hint:
          "The external URL (OpenShift Route or Ingress) to the Prometheus instance. This connects directly to Prometheus, bypassing the Kubernetes API service proxy which cannot forward authentication headers. Find the route with: oc get route prometheus-k8s -n openshift-monitoring -o jsonpath='https://{.spec.host}'"
      ) {
        TextField(
          "Prometheus ingress/route", text: $form.directUrl,
          prompt: Text("https://prometheus-k8s-openshift-monitoring.apps.example.com")
        )
        .labelsHidden()
        .commitOnBlur(saveAddress)
      }
      SettingSection(
        title: "Bearer token",
        hint:
          "Service account bearer token for authenticating to Prometheus. On OpenShift, Prometheus requires authentication via kube-rbac-proxy. Generate a long-lived token with: oc create token <service-account> -n openshift-monitoring --duration=8760h"
      ) {
        SecureField("Bearer token", text: $form.bearerToken, prompt: Text("eyJhbGciOi..."))
          .labelsHidden()
          .commitOnBlur(saveAddress)
      }
    }
  }

  private var addressHint: String {
    if isOpenShift {
      return
        "An address to the Prometheus service (<namespace>/<service>:<port>). For OpenShift this is typically openshift-monitoring/prometheus-k8s:9091. Can be left empty when using a Prometheus ingress/route."
    }
    if isGke {
      return
        "An address to the Google Managed Prometheus frontend (<namespace>/<service>:<port>), the query proxy that reads the GKE system metrics of the project. If left empty, Freelens looks for a service named gmp-frontend or frontend in the namespaces gmp-public, gmp-system, monitoring, default, then for a service labeled app=gmp-frontend or app=frontend in any namespace, and uses the first one whose pods run gke.gcr.io/prometheus-engine/frontend, on its port named \"web\" or else its first port. The metrics of every cluster of the project are shown unless that service has the annotation freelens.app/gke-cluster-name with the name of the GKE cluster. The frontend has to be deployed in the cluster with a Google service account that can read the metrics: see the Google Cloud documentation."
    }
    return
      "An address to an existing Prometheus installation (<namespace>/<service>:<port>). Freelens tries to auto-detect address if left empty."
  }

  private func saveAddress() {
    context.actions.savePrometheus(form, providerType: selected, of: id)
  }

  // MARK: Request

  @ViewBuilder
  private var requestSections: some View {
    SettingSection(
      title: "Prometheus request method",
      hint:
        "Select how metrics queries are sent to Prometheus. Default is POST. Switch to GET only when your Prometheus/proxy setup requires it."
    ) {
      Picker(
        "Prometheus request method",
        selection: Binding(
          get: { preferences.prometheusRequestMethod == "GET" ? "GET" : "POST" },
          set: { context.actions.saveRequestMethod($0, of: id) })
      ) {
        Text("POST").tag("POST")
        Text("GET").tag("GET")
      }
      .labelsHidden()
      .accessibilityIdentifier("cluster-prometheus-request-method-input")
    }
    SettingSection(
      title: "Filesystem mountpoints",
      hint:
        "A regexp for the label with the filesystem mountpoints that will create a graph for disk usage. For the root disk only use \"/\" and for all disks use \".*\"."
    ) {
      CommitTextField("Filesystem mountpoints", saved: mountpoints, prompt: initialFilesystemMountpoints) {
        context.actions.saveFilesystemMountpoints($0, of: id)
      }
    }
  }

  // MARK: Hidden metrics

  private var hiddenMetricsSection: some View {
    let hidden = preferences.hiddenMetrics ?? []
    return SettingSection(title: "Hide metrics from the UI") {
      HStack {
        Menu("Select metrics to hide...") {
          ForEach(ClusterMetricsResourceType.allCases, id: \.rawValue) { type in
            Toggle(
              type.rawValue,
              isOn: Binding(
                get: { hidden.contains(type.rawValue) },
                set: { isHidden in
                  var next = hidden.filter { $0 != type.rawValue }
                  if isHidden { next.append(type.rawValue) }
                  context.actions.setHiddenMetrics(next, of: id)
                }))
          }
        }
        .accessibilityIdentifier("cluster-metric-resource-type-input")
        Button("Hide all metrics") { context.actions.hideAllMetrics(of: id) }
        Button("Reset") { context.actions.showAllMetrics(of: id) }
      }
      if hidden.isEmpty {
        Text("All metrics are visible on the UI").foregroundStyle(.secondary)
      } else {
        FlowLayout(spacing: 6) {
          ForEach(hidden, id: \.self) { name in
            HStack(spacing: 2) {
              Badge(name)
              Button("Remove \(name)", systemImage: "xmark") {
                context.actions.setHiddenMetrics(hidden.filter { $0 != name }, of: id)
              }
              .labelStyle(.iconOnly)
              .buttonStyle(.borderless)
              .help("Remove")
            }
          }
        }
      }
    }
  }
}
