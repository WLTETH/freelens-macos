/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import DesignSystem
import Observation
import SidecarClient

/// The Helm repositories of the Kubernetes preferences, which main keeps with `helm repo`
/// (`features/helm-charts/child-features/preferences`).
@MainActor
@Observable
final class HelmRepositoriesModel {
  private(set) var active: [HelmRepository] = []
  private(set) var isLoadingActive = false
  /// Why the active repositories could not be listed. The controls hide while it is set.
  private(set) var errorMessage: String?
  private(set) var publicRepositories: [HelmRepository] = []
  private(set) var isLoadingPublic = false

  @ObservationIgnored var messaging: (any ShellMessaging)?
  @ObservationIgnored private let notifications: NotificationStore
  @ObservationIgnored private var loadedPublic = false

  init(notifications: NotificationStore) {
    self.notifications = notifications
  }

  func isActive(_ repository: HelmRepository) -> Bool {
    active.contains { $0.name == repository.name }
  }

  /// Lists the active repositories, and the public ones once.
  func load() async {
    async let activeLoad: Void = loadActive()
    if !loadedPublic {
      loadedPublic = true
      await loadPublic()
    }
    await activeLoad
  }

  func loadActive() async {
    guard let messaging else { return }
    isLoadingActive = true
    defer { isLoadingActive = false }
    do {
      let answer = try await messaging.request(PreferencesChannels.activeHelmRepositories, payload: .null)
      switch ChannelResult(answer) {
      case .success(let list):
        if case .array(let items) = list {
          active = items.compactMap(HelmRepository.init(json:))
        } else {
          active = []
        }
      case .failure(let error):
        fail(error)
      }
    } catch {
      fail(PreferencesModel.describe(error))
    }
  }

  private func fail(_ error: String) {
    notifications.showError(error)
    errorMessage = error
    active = []
  }

  private func loadPublic() async {
    guard let messaging else { return }
    isLoadingPublic = true
    defer { isLoadingPublic = false }
    let request: JSONValue = ["url": .string(HelmRepository.publicSearchUrl), "opts": ["timeout": 10_000]]
    guard let answer = try? await messaging.request(PreferencesChannels.downloadJson, payload: request),
      case .success(let response) = ChannelResult(answer)
    else {
      return
    }
    publicRepositories = HelmRepository.publicRepositories(fromSearch: response)
  }

  /// Adds a public repository that is not active, and removes one that is, as a choice of the
  /// list of public repositories does.
  func toggle(_ repository: HelmRepository) async {
    if isActive(repository) {
      await remove(repository)
    } else {
      _ = await add(repository)
    }
  }

  /// Adds a repository, and says whether it was added.
  @discardableResult
  func add(_ repository: HelmRepository) async -> Bool {
    do {
      guard let messaging else { throw PreferencesError.notConnected }
      let answer = try await messaging.request(PreferencesChannels.addHelmRepository, payload: repository.json)
      switch ChannelResult(answer) {
      case .success:
        notifications.showSuccess("Helm repository \(repository.name) has been added.")
        await loadActive()
        return true
      case .failure(let error):
        notifications.showError(error)
      }
    } catch {
      notifications.showError(PreferencesModel.describe(error))
    }
    return false
  }

  func remove(_ repository: HelmRepository) async {
    guard let messaging else { return }
    do {
      _ = try await messaging.request(PreferencesChannels.removeHelmRepository, payload: repository.json)
    } catch {
      notifications.showError(PreferencesModel.describe(error))
    }
    await loadActive()
  }
}
