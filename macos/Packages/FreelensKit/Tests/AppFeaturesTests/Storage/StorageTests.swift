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

@MainActor
@Suite struct StorageTests {
  private func context(transport: any KubeTransport = EchoTransport()) -> ResourceContext {
    ResourceKitFixtures.context(
      session: ResourceKitFixtures.session(transport: transport), page: "/persistent-volumes",
      registrations: StorageResources.registrations)
  }

  private func volume(
    _ name: String = "pv1", storageClass: String? = "fast", capacity: String? = "10Gi", phase: String? = "Bound",
    claim: String? = "data"
  ) -> PersistentVolume {
    let spec = [
      storageClass.map { #""storageClassName":"\#($0)""# }, capacity.map { #""capacity":{"storage":"\#($0)"}"# },
      claim.map { #""claimRef":{"kind":"PersistentVolumeClaim","name":"\#($0)","namespace":"team"}"# },
      #""accessModes":["ReadWriteOnce"]"#, #""nfs":{"server":"10.0.0.1","path":"/exports"}"#,
    ].compactMap { $0 }.joined(separator: ",")
    let status = phase.map { #","status":{"phase":"\#($0)"}"# } ?? ""
    return ConfigFixtures.object(
      #"{"apiVersion":"v1","kind":"PersistentVolume",\#(ConfigFixtures.metadata(name, namespace: nil)),"spec":{\#(spec)}\#(status)}"#
    )
  }

  private func claim(_ name: String = "data", namespace: String = "team", storage: String = "5Gi") -> PersistentVolumeClaim
  {
    ConfigFixtures.object(
      #"{"apiVersion":"v1","kind":"PersistentVolumeClaim",\#(ConfigFixtures.metadata(name, namespace: namespace)),"spec":{"storageClassName":"fast","resources":{"requests":{"storage":"\#(storage)"}}},"status":{"phase":"Pending"}}"#
    )
  }

  private func pod(_ name: String, claims: [String], namespace: String = "team") -> Pod {
    let volumes = claims.enumerated().map {
      #"{"name":"v\#($0.offset)","persistentVolumeClaim":{"claimName":"\#($0.element)"}}"#
    }.joined(separator: ",")
    return ConfigFixtures.object(
      #"{"apiVersion":"v1","kind":"Pod",\#(ConfigFixtures.metadata(name, namespace: namespace)),"spec":{"containers":[],"volumes":[\#(volumes)]}}"#
    )
  }

  @Test func registersAPageForEveryStorageItemOfTheSidebar() {
    let resources = ClusterResources(
      registrations: StorageResources.registrations, notifications: nil, defaults: ResourceKitFixtures.defaults())
    let sidebar = ClusterSidebarMenu.entries.filter { $0.parentId == ClusterSidebarMenu.ID.storage }.compactMap(\.path)
    #expect(Set(sidebar) == ["/persistent-volume-claims", "/persistent-volumes", "/storage-classes"])
    for path in sidebar { #expect(resources.page(for: path) != nil, "no page at \(path)") }
    let link = ResourceLink(resource: PersistentVolume.resource, name: "pv1", namespace: nil)
    #expect(resources.kind(for: link) != nil)
  }

  // MARK: Persistent volumes

  @Test func theVolumeListHasTheColumnsOfTheElectronList() {
    let columns = PersistentVolumesResources.columns(context())
    #expect(columns.map(\.id) == ["name", "storage-class", "capacity", "claim", "age", "status"])
    #expect(columns.map(\.title) == ["Name", "Storage Class", "Capacity", "Claim", "Age", "Status"])
    #expect(columns.map { $0.sortKey != nil } == [true, true, true, false, true, true])
    let list = PersistentVolumesResources.list
    #expect(list.tableId == "storage_volumes")
    #expect(list.title == "Persistent Volumes")
    #expect(list.isConfigurable)
    #expect(list.add == nil)
  }

  @Test func theVolumeListSortsByBytesAndSearchesTheClaim() throws {
    let columns = PersistentVolumesResources.columns(context())
    let capacity = try #require(columns.first { $0.id == "capacity" }?.sortKey)
    #expect(capacity(volume(capacity: "1Gi")) == .number(1_073_741_824))
    #expect(capacity(volume(capacity: nil)) == .number(0))
    #expect(capacity(volume(capacity: "500Mi")) != capacity(volume(capacity: "1Gi")))
    let texts = PersistentVolumesResources.list.searchFilters.flatMap { $0(volume()) }
    #expect(texts.contains("data"))
    #expect(texts.contains("pv1"))
  }

  @Test func theVolumeStatusHasTheColorsOfTheElectronStyles() {
    #expect(StorageStatus.tone(ofVolume: "Bound") == .ok)
    #expect(StorageStatus.tone(ofVolume: "Available") == .success)
    #expect(StorageStatus.tone(ofVolume: "Released") == .warning)
    #expect(StorageStatus.tone(ofVolume: "Failed") == .error)
    #expect(StorageStatus.tone(ofVolume: "-") == nil)
    #expect(volume(phase: nil).phase == "-")
  }

  @Test func theVolumeLinksTheClassAndTheClaim() throws {
    #expect(StorageStatus.storageClassLink("fast")?.path == "/apis/storage.k8s.io/v1/storageclasses/fast")
    #expect(StorageStatus.storageClassLink("") == nil)
    let claim = try #require(volume().spec?.claimRef)
    #expect(PersistentVolumesResources.claimLink(claim)?.path == "/api/v1/namespaces/team/persistentvolumeclaims/data")
  }

  // MARK: Persistent volume claims

  @Test func theClaimListHasTheColumnsOfTheElectronList() {
    let columns = PersistentVolumeClaimsResources.columns(context())
    #expect(columns.map(\.id) == ["name", "namespace", "storage-class", "size", "pods", "age", "status"])
    #expect(columns.map(\.title) == ["Name", "Namespace", "Storage class", "Size", "Pods", "Age", "Status"])
    #expect(columns.allSatisfy { $0.sortKey != nil })
    let list = PersistentVolumeClaimsResources.list
    #expect(list.tableId == "storage_volume_claims")
    #expect(list.title == "Persistent Volume Claims")
    #expect(list.isConfigurable)
  }

  @Test func theClaimListSortsBySizeInBytes() throws {
    let columns = PersistentVolumeClaimsResources.columns(context())
    let size = try #require(columns.first { $0.id == "size" }?.sortKey)
    #expect(size(claim(storage: "2Gi")) == .number(2_147_483_648))
    #expect(!claim().phase.isEmpty)
  }

  @Test func theIndexFindsThePodsOfAClaimInItsNamespace() {
    let index = ClaimPodIndex()
    let mine = claim("data", namespace: "team")
    index.apply(claims: [mine, claim("data", namespace: "other")])
    index.apply(pods: [
      pod("a", claims: ["data", "data"]), pod("b", claims: ["logs"]), pod("c", claims: ["data"]),
      pod("d", claims: ["data"], namespace: "other"),
    ])
    #expect(index.pods(of: mine).map(\.name) == ["a", "c"])
    #expect(ClaimPodNames.shared.names(of: mine) == ["a", "c"])
    #expect(index.revision == 2)
    index.apply(pods: [])
    #expect(index.pods(of: mine).isEmpty)
    #expect(ClaimPodNames.shared.names(of: mine).isEmpty)
  }

  @Test func theClaimListSortsAndSearchesByTheNamesOfItsPods() throws {
    let index = ClaimPodIndex()
    let mine = claim()
    index.apply(claims: [mine])
    index.apply(pods: [pod("web-1", claims: ["data"]), pod("web-2", claims: ["data"])])
    let columns = PersistentVolumeClaimsResources.columns(context(), index: index)
    let pods = try #require(columns.first { $0.id == "pods" }?.sortKey)
    #expect(pods(mine) == .list([.text("web-1"), .text("web-2")]))
    let texts = PersistentVolumeClaimsResources.list.searchFilters.flatMap { $0(mine) }
    #expect(texts.contains("web-2"))
  }

  @Test func theClaimStatusHasTheColorsOfTheElectronStyles() {
    #expect(StorageStatus.tone(ofClaim: "Bound") == .ok)
    #expect(StorageStatus.tone(ofClaim: "Pending") == .warning)
    #expect(StorageStatus.tone(ofClaim: "Lost") == .error)
  }

  // MARK: Storage classes

  @Test func theClassListHasTheColumnsOfTheElectronList() throws {
    let columns = StorageClassesResources.columns(context())
    #expect(columns.map(\.id) == ["name", "provision", "reclaim", "default", "age"])
    #expect(columns.map(\.title) == ["Name", "Provisioner", "Reclaim Policy", "Default", "Age"])
    // Provisioner and reclaim policy sort; the default flag does not.
    #expect(columns.map { $0.sortKey != nil } == [true, true, true, false, true])
    let list = StorageClassesResources.list
    #expect(list.tableId == "storage_classes")
    #expect(list.title == "Storage Classes")
    let texts = list.searchFilters.flatMap { $0(storageClass()) }
    #expect(texts.contains("ebs.csi.aws.com"))
  }

  private func storageClass(_ name: String = "fast", isDefault: Bool = false) -> StorageClass {
    let annotation = isDefault ? #","annotations":{"storageclass.kubernetes.io/is-default-class":"true"}"# : ""
    return ConfigFixtures.object(
      #"{"apiVersion":"storage.k8s.io/v1","kind":"StorageClass",\#(ConfigFixtures.metadata(name, namespace: nil, extra: annotation)),"provisioner":"ebs.csi.aws.com","parameters":{"type":"gp3","fsType":"ext4"}}"#
    )
  }

  @Test func aClassShowsItsDefaultAndReclaimPolicy() {
    #expect(storageClass(isDefault: true).isDefault)
    #expect(!storageClass().isDefault)
    #expect(storageClass().reclaimPolicy == "Delete")
    #expect(storageClass().bindingMode == "-")
  }

  @Test func aClassFindsItsVolumesByName() {
    let all = [volume("a", storageClass: "fast"), volume("b", storageClass: "slow"), volume("c", storageClass: "fast")]
    #expect(StorageClassesResources.volumes(of: storageClass(), in: all).map(\.name) == ["a", "c"])
  }

  @Test func theVolumesOfAClassSortByColumn() {
    let all = [
      volume("a", capacity: "2Gi", phase: "Released"), volume("b", capacity: "1Gi", phase: "Bound"),
      volume("c", capacity: "3Gi", phase: "Available"),
    ]
    // The table starts by name, descending, as `VolumeDetailsList` does.
    #expect(StorageClassVolumes.sorted(all, by: .name).map(\.name) == ["c", "b", "a"])
    #expect(StorageClassVolumes.sorted(all, by: .capacity).map(\.name) == ["b", "a", "c"])
    #expect(StorageClassVolumes.sorted(all, by: .status).map(\.name) == ["c", "b", "a"])
  }

  // MARK: Delete

  @Test func deletingAVolumeSendsADelete() async throws {
    let transport = EchoTransport()
    let context = context(transport: transport)
    let kind = PersistentVolumesResources.kind
    try await ResourceDelete.delete(
      volume(), resource: kind.resource, mode: .delete, client: context.session.client)
    let request = try #require(transport.requests.first { $0.method == "DELETE" })
    #expect(request.path.contains("/api/v1/persistentvolumes/pv1"))
  }
}
