/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import AppKit
import DesignSystem
import KubeKit
import SwiftUI

/// A logs tab: the pod and container pickers, the search, the lines and the choices of what shows.
struct PodLogsView: View {
  let tab: DockTab
  let context: DockContext
  let sessions: LogSessions
  @State private var session: LogSession?
  @State private var isMissing = false
  @State private var query = ""
  @State private var count = 0
  @State private var current = 0
  @State private var isFarFromEnd = false
  @State private var isDownloading = false
  @FocusState private var searches: Bool

  /// Kept with the session, so that the tab shows again where the user was.
  private var controller: LogTextController { sessions.controller(tab.id) }

  var body: some View {
    Group {
      if let session {
        content(session)
      } else if isMissing {
        ContentUnavailableView("These logs cannot be restored.", systemImage: "text.alignleft")
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: context.session != nil) { await run() }
  }

  /// Reads the logs while the tab shows, and follows them every ten seconds.
  private func run() async {
    if session == nil { session = sessions.sessions[tab.id] }
    if session == nil {
      let data = DockTabData.of(LogSessions.key, context: context)
      guard let entry = await data.entry(tab.id) else { return }
      guard let stored = entry.flatMap(LogTabData.init(stored:)) else {
        isMissing = true
        return
      }
      session = sessions.sessions[tab.id] ?? sessions.make(tab.id, data: stored, context: context)
    }
    guard let session, context.session != nil else { return }
    session.maxCombinedPods = LogPreferences.read(context.resources).maxCombinedPods
    // A tab that shows again keeps its lines, the older ones included.
    if session.lines == nil || session.failed { await session.reload() } else { await session.loadNewer() }
    while !Task.isCancelled {
      do { try await Task.sleep(for: .seconds(10)) } catch { return }
      await session.loadNewer()
    }
  }

  private func content(_ session: LogSession) -> some View {
    VStack(spacing: 0) {
      selectors(session)
      Divider()
      list(session)
      Divider()
      controls(session)
    }
    .controlSize(.small)
  }

  // MARK: Pickers and search

  private func selectors(_ session: LogSession) -> some View {
    HStack(spacing: 10) {
      LabeledContent("Namespace") { Badge(session.data.namespace, isExpandable: false) }
      if let owner = session.data.owner {
        LabeledContent("Owner") { Badge("\(owner.kind) \(owner.name)", isExpandable: false) }
      }
      if session.data.combined {
        let shown = session.sourcePods.count
        let all = session.workloadPods.count
        LabeledContent("Pods") {
          Badge(shown == all ? "\(shown) \(shown == 1 ? "pod" : "pods")" : "\(shown) of \(all) pods", isExpandable: false)
            .help(session.sourcePods.map(\.name).joined(separator: ", "))
        }
      } else {
        Picker(
          "Pod",
          selection: Binding { session.data.selectedPodId } set: { select(pod: $0, session) }
        ) {
          ForEach(session.ownerPods, id: \.id) { Text($0.name).tag($0.id) }
        }
        .frame(maxWidth: 280)
      }
      if let pod = session.pod {
        Picker(
          "Container",
          selection: Binding { session.data.selectedContainer } set: { select(container: $0, session) }
        ) {
          containers("Containers", pod.containers, pod: pod)
          containers("Init Containers", pod.initContainers, pod: pod)
          containers("Ephemeral Containers", pod.ephemeralContainers, pod: pod)
        }
        .frame(maxWidth: 240)
      }
      Spacer(minLength: 0)
      search
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
  }

  @ViewBuilder
  private func containers(_ title: String, _ containers: [Container], pod: Pod) -> some View {
    if !containers.isEmpty {
      Section(title) {
        ForEach(containers, id: \.name) { container in
          Text(
            container.name == LogTabData.defaultContainer(of: pod) ? "\(container.name) (default)" : container.name
          )
          .tag(container.name)
        }
      }
    }
  }

  private var search: some View {
    HStack(spacing: 4) {
      TextField("Search...", text: $query)
        .textFieldStyle(.roundedBorder)
        .frame(width: 180)
        .focused($searches)
        .onSubmit { move(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
        .onExitCommand { query = "" }
      if count > 0 {
        Text("\(current + 1) / \(count)").monospacedDigit().foregroundStyle(.secondary)
      }
      Button("Previous", systemImage: "chevron.up") { move(-1) }
        .disabled(count == 0)
        .help("Previous")
      Button("Next", systemImage: "chevron.down") { move(1) }
        .disabled(count == 0)
        .help("Next")
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .background {
      Button("Find", action: startSearch)
        .keyboardShortcut("f")
        .disabled(!context.dock.isFocused)
        .hidden()
        .accessibilityHidden(true)
    }
    .task(id: query) {
      // The search waits until the user pauses.
      do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
      runSearch()
    }
  }

  private func startSearch() {
    let selected = controller.textView.selectedRange()
    if selected.length > 0 {
      let text = (controller.shownText as NSString).substring(with: selected)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { query = text }
    }
    searches = true
  }

  private func runSearch() {
    count = controller.find(query)
    current = min(current, max(0, count - 1))
    if count > 0 { controller.reveal(current) }
  }

  /// The lines changed: the matches move, and the view stays where it is.
  private func searchAgain() {
    guard !query.isEmpty else { return }
    count = controller.find(query)
    current = min(current, max(0, count - 1))
  }

  private func move(_ step: Int) {
    guard count > 0 else { return runSearch() }
    current = (current + step + count) % count
    controller.reveal(current)
  }

  // MARK: Lines

  @ViewBuilder
  private func list(_ session: LogSession) -> some View {
    if let lines = session.lines, !lines.isEmpty {
      let timestamps = session.data.showTimestamps
      let zone = LogPreferences.timeZone(context.resources)
      LogText(
        controller: controller, lines: lines, formatKey: "\(timestamps) \(zone.identifier)",
        format: { line in
          guard timestamps else { return LogLines.removingTimestamp(line) }
          guard let stamp = LogLines.timestamp(line) else { return line }
          return LogLines.format(stamp, in: zone) + line[stamp.endIndex...]
        },
        wraps: session.data.showWordWrap, changed: searchAgain
      )
      .overlay(alignment: .bottomTrailing) {
        if isFarFromEnd {
          Button("To bottom", systemImage: "arrow.down.to.line") { controller.scrollToEnd() }
            .buttonStyle(.glass)
            .padding(10)
        }
      }
      .onAppear {
        controller.onTop = { Task { await session.loadOlder() } }
        controller.onFarFromEnd = { value in
          Task { @MainActor in isFarFromEnd = value }
        }
        controller.textView.onFind = { action in
          switch action {
          case .showFindInterface: startSearch()
          case .nextMatch: move(1)
          case .previousMatch: move(-1)
          default: return false
          }
          return true
        }
      }
    } else if session.lines != nil {
      ContentUnavailableView(
        "There are no logs available for container \(session.data.selectedContainer)", systemImage: "text.alignleft")
    } else if session.isPodMissing {
      ContentUnavailableView("There is no pod to read logs from.", systemImage: "shippingbox")
    } else {
      ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Loading logs")
    }
  }

  // MARK: Controls

  private func controls(_ session: LogSession) -> some View {
    HStack(spacing: 12) {
      if let stamp = session.lines.flatMap(LogLines.firstTimestamp), let time = LogLines.milliseconds(stamp) {
        Text("Logs from \(Date(timeIntervalSince1970: Double(time) / 1000).formatted())")
          .foregroundStyle(.secondary)
        Button("Load older") { Task { await session.loadOlder() } }
          .buttonStyle(.link)
      }
      Spacer(minLength: 0)
      Toggle(
        "Show timestamps",
        isOn: Binding { session.data.showTimestamps } set: { value in
          session.update { $0.showTimestamps = value }
          LogPreferences.write(context.resources) { $0.showTimestamps = value }
        })
      Toggle(
        "Word wrap",
        isOn: Binding { session.data.showWordWrap } set: { value in
          session.update { $0.showWordWrap = value }
          LogPreferences.write(context.resources) { $0.showWordWrap = value }
        })
      Toggle(
        "Show previous terminated container",
        isOn: Binding { session.data.showPrevious } set: { value in
          session.update { $0.showPrevious = value }
          Task { await session.reload() }
        })
      Menu("Download") {
        Button("Visible logs") { downloadVisible(session) }
        Button("All logs") { Task { await downloadAll(session) } }
      }
      .fixedSize()
      .disabled(isDownloading || session.lines?.isEmpty != false)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
  }

  private func select(pod id: String, _ session: LogSession) {
    guard let pod = session.ownerPods.first(where: { $0.id == id }) else { return }
    session.update {
      $0.selectedPodId = id
      $0.selectedContainer = LogTabData.defaultContainer(of: pod) ?? ""
    }
    context.dock.renameTab(tab.id, title: "Pod \(pod.name)")
    Task { await session.reload() }
  }

  private func select(container: String, _ session: LogSession) {
    session.update { $0.selectedContainer = container }
    Task { await session.reload() }
  }

  // MARK: Download

  private func fileName(_ session: LogSession) -> String? {
    session.data.combined ? session.data.owner?.name ?? session.sourcePods.first?.name : session.sourcePods.first?.name
  }

  private func downloadVisible(_ session: LogSession) {
    guard let lines = session.lines, let name = fileName(session) else { return }
    save(
      LogDownload.visible(lines, timestamps: session.data.showTimestamps, combined: session.data.combined),
      as: LogDownload.fileName(name))
  }

  private func downloadAll(_ session: LogSession) async {
    let notifications = context.resources?.notifications
    guard let name = fileName(session), let first = session.sourcePods.first else { return }
    isDownloading = true
    defer { isDownloading = false }
    let source = sessions.source(context)
    let query = LogQuery(
      container: session.data.selectedContainer, previous: session.data.showPrevious,
      timestamps: session.data.showTimestamps)
    if session.data.combined {
      let result = await LogDownload.combined(
        source, namespace: session.data.namespace, pods: session.sourcePods.map(\.name), query: query)
      if !result.failed.isEmpty {
        notifications?.showError("Can't read the logs of \(LogDownload.name(result.failed))")
      }
      guard !result.text.isEmpty else {
        notifications?.showError("No logs to download")
        return
      }
      save(result.text, as: LogDownload.fileName(name))
      if !result.cut.isEmpty {
        notifications?.showInfo(
          "The logs of \(LogDownload.name(result.cut)) do not fit in the 32 MiB of a download: the file has only their most recent lines"
        )
      }
    } else {
      do {
        let logs = try await source.logs(namespace: session.data.namespace, pod: first.name, query: query)
        guard !logs.isEmpty else {
          notifications?.showError("No logs to download")
          return
        }
        let prefix = session.data.selectedContainer.isEmpty ? name : session.data.selectedContainer
        save(logs, as: LogDownload.fileName(prefix))
      } catch {
        notifications?.showError("Can't download logs: \(EditorFailure.describe(error))")
      }
    }
  }

  private func save(_ text: String, as name: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Data(text.utf8).write(to: url, options: .atomic)
    } catch {
      context.resources?.notifications?.showError("Can't save the logs: \(error.localizedDescription)")
    }
  }
}
