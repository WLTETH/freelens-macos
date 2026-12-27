/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Foundation
import KubeKit
import Observation
import SwiftUI

/// The service accounts of a cluster: the list at `/service-accounts` (`ServiceAccounts`), the details of
/// an account (`ServiceAccountsDetails`) and its menu (`ServiceAccountMenu`).
@MainActor
enum ServiceAccountsResources {
  static let path = "/service-accounts"

  static var registrations: [ClusterResourceRegistration] {
    [.page(path) { ServiceAccountsPage(context: $0) }, .kind(kind)]
  }

  static var kind: ResourceKind<ServiceAccount> {
    ResourceKind(
      ServiceAccount.self,
      details: { account, context in AnyView(ServiceAccountDetailsSection(account: account, context: context)) },
      menuItems: { account, context in menuItems(account, context: context) })
  }

  static var list: ResourceList<ServiceAccount> {
    ResourceList(
      kind: kind, title: "Service Accounts", tableId: "access_service_accounts",
      add: ResourceAdd(help: "Create new Service Account") { context, close in
        AnyView(
          AccessNamedObjectDialog(
            title: "Create Service Account", nameLabel: "Account Name", namePrompt: "Enter a name",
            validate: { AddSecretModel.isSystemName($0) ? nil : AddSecretModel.systemNameMessage }, isNamespaced: true,
            create: { model in await create(model, context: context) }, context: context, close: close))
      },
      isConfigurable: true,
      columns: { context in
        [
          .text(id: "name", title: "Name", minWidth: 120, idealWidth: 240) { $0.name },
          .namespace(context: context),
          .age(id: "age"),
        ]
      })
  }

  /// `createAccount`: the name is lowercase and trimmed. The account is read again after it is created,
  /// as the answer to the create has no `secrets` yet.
  static func create(_ model: AccessCreateModel, context: ResourceContext) async -> Bool {
    model.name = model.name.trimmingCharacters(in: .whitespaces).lowercased()
    let name = model.name
    let namespace = model.namespace
    return await model.create(
      ServiceAccount.self, namespaced: true, fallback: "Unknown error occurred while creating service account",
      context: context
    ) { _ in
      try await context.session.client.get(
        ServiceAccount.self, resource: ServiceAccount.resource, name: name, namespace: namespace)
    }
  }

  /// The Kubeconfig item (`ServiceAccountMenu`).
  static func menuItems(_ account: ServiceAccount, context: ResourceContext) -> [ObjectMenuItem] {
    [
      ObjectMenuItem(id: "service-account-kubeconfig", title: "Kubeconfig", systemImage: "doc.text") {
        ServiceAccountKubeconfig.shared.open(account, context: context)
      }
    ]
  }
}

/// The page of the service accounts: the list, and the dialog of a kubeconfig that its menu opens.
struct ServiceAccountsPage: View {
  let context: ResourceContext

  var body: some View {
    ResourceListPage(list: ServiceAccountsResources.list, context: context)
      .serviceAccountKubeconfigSheet()
  }
}

// MARK: Kubeconfig

/// Opens the kubeconfig of a service account in the dialog that shows a kubeconfig
/// (`openServiceAccountKubeConfigDialog`). Main writes it from the token secret of the account, at
/// `/kubeconfig/service-account/<namespace>/<name>` of the API of the proxy.
@MainActor
@Observable
final class ServiceAccountKubeconfig {
  static let shared = ServiceAccountKubeconfig()

  let hosts = SheetHosts()
  /// The presenter of the dialog, made when the first kubeconfig opens; it holds the data that shows.
  private(set) var presenter: KubeconfigDialogPresenter?

  init() {}

  func open(_ account: ServiceAccount, context: ResourceContext) {
    let notifications = context.resources.notifications ?? NotificationStore()
    let presenter = self.presenter ?? KubeconfigDialogPresenter(notifications: notifications)
    self.presenter = presenter
    presenter.open(title: "\(account.name) kubeconfig") {
      try await Self.load(account, client: context.session.client, clusterId: context.clusterId)
    }
  }

  /// The text of the kubeconfig. The route is an API of main, so it goes to the proxy as it is.
  static func load(_ account: ServiceAccount, client: KubeClient, clusterId: String) async throws -> String {
    let data = try await client.send(KubeRequest(path: requestPath(account)))
    return String(decoding: data, as: UTF8.self)
  }

  static func requestPath(_ account: ServiceAccount) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    func segment(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value }
    return "/api/kubeconfig/service-account/\(segment(account.namespace ?? "default"))/\(segment(account.name))"
  }
}

extension View {
  /// The kubeconfig dialog of a service account, on the view that hosts the sheets of the accounts.
  func serviceAccountKubeconfigSheet() -> some View {
    modifier(ServiceAccountKubeconfigHost())
  }
}

private struct ServiceAccountKubeconfigHost: ViewModifier {
  @State private var kubeconfig = ServiceAccountKubeconfig.shared

  func body(content: Content) -> some View {
    content.modifier(
      SheetHost(
        hosts: kubeconfig.hosts,
        item: Binding {
          kubeconfig.presenter?.data
        } set: {
          if $0 == nil { kubeconfig.presenter?.close() }
        }
      ) { data in
        if let presenter = kubeconfig.presenter { KubeconfigDialog(data: data, presenter: presenter) }
      })
  }
}

// MARK: Details

/// A secret of an account that is loaded, or the name of one that is not found.
enum AccountSecret: Identifiable {
  case found(Secret)
  case missing(String)

  var id: String {
    switch self {
    case .found(let secret): secret.id
    case .missing(let name): "missing:\(name)"
    }
  }
}

/// The secrets of a service account: the tokens in the namespace, and the secrets it mounts and pulls
/// images with, which it loads by name.
@MainActor
@Observable
final class ServiceAccountSecrets {
  private(set) var tokens: [Secret] = []
  private(set) var mountable: [AccountSecret] = []
  private(set) var imagePullSecrets: [AccountSecret] = []
  private(set) var isLoaded = false

  /// The secrets that name the account in their annotation `kubernetes.io/service-account.name`.
  nonisolated static func tokens(of account: ServiceAccount, in secrets: [Secret]) -> [Secret] {
    secrets.filter {
      $0.namespace == account.namespace
        && $0.metadata.annotations?["kubernetes.io/service-account.name"] == account.name
    }
  }

  func run(account: ServiceAccount, session: ClusterSession) async {
    let store = session.stores.store(of: Secret.self)
    let namespace = account.namespace ?? ""
    let updates = await store.updates()
    let loading = Task { [weak self] in
      async let secrets = Self.load(account.secrets?.compactMap(\.name) ?? [], namespace: namespace, store: store)
      async let pulls = Self.load(account.imagePullSecrets?.map(\.name) ?? [], namespace: namespace, store: store)
      let (loadedSecrets, loadedPulls) = await (secrets, pulls)
      guard !Task.isCancelled else { return }
      self?.mountable = loadedSecrets
      self?.imagePullSecrets = loadedPulls
      self?.isLoaded = true
    }
    defer { loading.cancel() }
    for await snapshot in updates {
      tokens = Self.tokens(of: account, in: snapshot.items)
    }
  }

  /// `defensiveLoadSecret`: a secret that cannot be loaded stays as its name.
  private static func load(_ names: [String], namespace: String, store: KubeObjectStore<Secret>) async
    -> [AccountSecret]
  {
    await withTaskGroup(of: (Int, AccountSecret).self) { group in
      for (index, name) in names.enumerated() {
        group.addTask {
          if let secret = try? await store.load(name: name, namespace: namespace) { return (index, .found(secret)) }
          return (index, .missing(name))
        }
      }
      var result: [(Int, AccountSecret)] = []
      for await item in group { result.append(item) }
      return result.sorted { $0.0 < $1.0 }.map(\.1)
    }
  }
}

struct ServiceAccountDetailsSection: View {
  let account: ServiceAccount
  let context: ResourceContext
  @State private var model = ServiceAccountSecrets()

  var body: some View {
    Group {
      if !model.tokens.isEmpty {
        DetailRow("Tokens") { secretLinks(model.tokens.map { AccountSecret.found($0) }) }
      }
      if !(account.imagePullSecrets ?? []).isEmpty {
        DetailRow("ImagePullSecrets") {
          if model.isLoaded {
            secretLinks(model.imagePullSecrets)
          } else {
            ProgressView().controlSize(.small)
          }
        }
      }
      DetailSectionTitle("Mountable secrets")
      if model.isLoaded {
        ForEach(model.mountable) { secret in AccountSecretView(secret: secret) }
      } else if !(account.secrets ?? []).isEmpty {
        ProgressView().frame(maxWidth: .infinity)
      }
    }
    .task(id: account.id) { await model.run(account: account, session: context.session) }
    .serviceAccountKubeconfigSheet()
  }

  private func secretLinks(_ secrets: [AccountSecret]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(secrets) { secret in
        switch secret {
        case .found(let found):
          ResourceCells.link(
            found.name, to: ResourceLink(resource: Secret.resource, name: found.name, namespace: found.namespace),
            context: context)
        case .missing(let name):
          HStack(spacing: 4) {
            Text(name)
            Image(systemName: "exclamationmark.triangle")
              .foregroundStyle(StatusTone.warning.text)
              .help("Secret is not found")
              .accessibilityLabel("Secret is not found")
          }
        }
      }
    }
  }
}

/// One mountable secret: its name, its token behind a lock, when it was created and its type
/// (`ServiceAccountsSecret`).
struct AccountSecretView: View {
  let secret: AccountSecret
  @State private var showToken = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      row("Name", Text(name))
      row("Value", value)
      row("Created at", Text(created))
      row("Type", Text(type))
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    .padding(.vertical, 2)
  }

  private func row(_ name: String, _ value: some View) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text("\(name):")
        .foregroundStyle(.secondary)
      value
        .textSelection(.enabled)
      Spacer(minLength: 0)
    }
  }

  @ViewBuilder
  private var value: some View {
    switch secret {
    case .missing:
      Text("<unknown>")
    case .found(let found):
      if showToken {
        Text(found.token ?? "")
          .font(.system(.body, design: .monospaced))
          .lineLimit(3)
      } else {
        HStack(spacing: 6) {
          Text(String(repeating: "•", count: 16))
          Button {
            showToken = true
          } label: {
            Image(systemName: "lock.open")
          }
          .buttonStyle(.borderless)
          .help("Show value")
          .accessibilityLabel("Show value")
        }
      }
    }
  }

  private var name: String {
    switch secret {
    case .found(let found): found.name
    case .missing(let name): name
    }
  }

  private var created: String {
    guard case .found(let found) = secret, let stamp = found.metadata.creationTimestamp,
      let date = ResourceTime.parse(stamp)
    else { return "<unknown>" }
    return date.formatted(date: .long, time: .shortened)
  }

  private var type: String {
    guard case .found(let found) = secret else { return "<unknown>" }
    return found.type ?? ""
  }
}
