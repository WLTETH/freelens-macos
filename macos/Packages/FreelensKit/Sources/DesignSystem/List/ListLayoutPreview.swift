/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import SwiftUI

struct SamplePod: Identifiable, Sendable {
  let id: String
  let name: String
  let namespace: String
  let containers: [BrickState]
  let restarts: Int
  let status: String
  let tone: StatusTone

  static let all: [SamplePod] = [
    SamplePod(id: "1", name: "nginx-7c5d", namespace: "default", containers: [.running], restarts: 0, status: "Running", tone: .ok),
    SamplePod(id: "2", name: "api-server-2", namespace: "backend", containers: [.running, .restarted], restarts: 3, status: "Running", tone: .ok),
    SamplePod(id: "3", name: "api-server-10", namespace: "backend", containers: [.waiting], restarts: 0, status: "Pending", tone: .warning),
    SamplePod(id: "4", name: "migrate-db", namespace: "backend", containers: [.terminated], restarts: 0, status: "Succeeded", tone: .success),
    SamplePod(id: "5", name: "worker_queue", namespace: "jobs", containers: [.failed], restarts: 12, status: "CrashLoopBackOff", tone: .error),
  ]
}

/// A pod list with the detail panel, as a cluster view puts them together.
struct ListLayoutPreview: View {
  @State var search = ""
  @State var sort = ListSortParams(sortBy: "name", orderBy: .asc)
  @State var hidden = HiddenColumns()
  @State var selection: Set<SamplePod.ID> = []
  @State var detail: SamplePod.ID?
  @State var confirm = ConfirmPresenter()
  var state: ListLoadState = .loaded
  var items = SamplePod.all

  var columns: [ListColumn<SamplePod>] {
    [
      .text(id: "name", title: "Name", minWidth: 140) { $0.name },
      ListColumn(id: "containers", title: "Containers", minWidth: 80) { pod in
        HStack(spacing: 8) {
          ForEach(Array(pod.containers.enumerated()), id: \.offset) { _, state in
            StatusBrick(state, label: state.rawValue)
          }
        }
      },
      .text(id: "namespace", title: "Namespace") { $0.namespace },
      ListColumn(id: "restarts", title: "Restarts", sortKey: { .number(Double($0.restarts)) }) { pod in
        Text(String(pod.restarts)).monospacedDigit()
      },
      ListColumn(id: "status", title: "Status", sortKey: { .text($0.status) }) { pod in
        Text(pod.status).foregroundStyle(pod.tone.text)
      },
    ]
  }

  var body: some View {
    let detailPod = items.first { $0.id == detail }
    ListLayout(
      title: "Pods", tableId: "workloads_pods", items: items, state: state, columns: columns,
      searchFilters: [{ [$0.name, $0.namespace, $0.status] }], searchPrompt: "Search Pods...",
      info: state == .loaded ? nil : AnyView(Text("Failed to load pods from namespace backend")), search: $search, sort: $sort,
      hiddenColumns: $hidden, isConfigurable: true, selection: $selection, detailItem: $detail,
      rowName: \.name,
      actions: ListActions(
        rowMenu: { pod in
          ObjectMenuItems.standard(
            for: DeletableObject(kind: "Pod", namespace: pod.namespace, name: pod.name, podPhase: pod.status),
            clusterName: "kind-dev", isEditable: true, isRemovable: true, confirm: confirm, onEdit: {},
            onDelete: { _ in })
        },
        remove: { _ in }),
      confirm: confirm
    )
    .detailPanel(isPresented: Binding { detail != nil } set: { if !$0 { detail = nil } }) {
      if let pod = detailPod {
        DetailPanel(title: "Pod: \(pod.name)", onClose: { detail = nil }) {
          DetailRow("Name", value: pod.name)
          DetailRow("Namespace", value: pod.namespace)
          DetailRow("Status") { Text(pod.status).foregroundStyle(pod.tone.text) }
          DetailLabelsRow("Labels", labels: ["app=\(pod.name)"])
        }
      }
    }
    .confirmDialog(confirm)
  }
}

#Preview("List layout") {
  NavigationSplitView {
    List { Label("Pods", systemImage: "cube") }
  } detail: {
    ListLayoutPreview()
  }
  .frame(width: 1100, height: 520)
}

#Preview("List layout, loading") {
  NavigationStack { ListLayoutPreview(state: .loading, items: []) }
}

#Preview("List layout, failed") {
  NavigationStack { ListLayoutPreview(state: .failed(), items: []) }
}
