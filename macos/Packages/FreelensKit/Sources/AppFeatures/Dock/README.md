# Dock

The host of the dock below the pages of a cluster: the tab bar, the "New tab"
menu, resize, minimise, full size, the shortcuts, and the state of each cluster.
It ports `packages/core/src/renderer/components/dock/`, without the contents of
the tabs.

## Add a kind of tab

1. In your folder, describe the kind:

   ```swift
   @MainActor
   enum LogsDockTab {
     static let kind = "pod-logs"  // `TabKind` of the Electron app

     static func tabKind() -> DockTabKind {
       DockTabKind(
         kind: kind, systemImage: "text.alignleft",
         content: { tab, context in PodLogsView(tab: tab, context: context) },
         onClose: { tab, context in PodLogsStore.shared.drop(tab.id) },
         install: { docks in
           docks.resources?.actions.logs = { [weak docks] object, container in
             docks?.activeStore?.createTab(kind: kind, title: "Pod \(object.name)")
           }
         })
     }
   }
   ```

2. Add one line to `DockTabKinds.swift`:

   ```swift
   LogsDockTab.tabKind(),
   ```

## The parts of a kind

| Part           | Does                                                                                                                      |
| -------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `kind`         | The stored `kind`. Titles are numbered per `kind`, as in Electron.                                                        |
| `matches`      | Takes only some tabs of a `kind`: a drain is a `terminal` tab with `nodeDrain`. List such a kind before the general one.  |
| `systemImage`  | The icon of the tab.                                                                                                      |
| `newTab`       | The item of the "New tab" menu: title, icon, `orderNumber` and `create`. The menu shows only when a kind has one.         |
| `content`      | The view of the selected tab.                                                                                             |
| `accessory`    | A control in the tab, such as "Restart session".                                                                          |
| `confirmClose` | A question before the user closes the tab; `nil` closes it at once. `DockStore.closeTab` never asks.                      |
| `onClose`      | Runs after the tab is closed: stop what it runs and drop its data.                                                        |
| `onDisconnect` | Runs when a cluster disconnects. End what the tabs of that cluster run, as removing its frame does.                       |
| `isValid`      | Async. `false` closes a saved tab at load, as `tabDataValidator` does; it may read `context.storage`.                     |
| `install`      | Runs once at start. Set the action slots here (`docks.resources?.actions`, `NodeShellActions.shared`, `HelmEditorSlots`). |

`isValid` returns `true` when `context.storage.read` gives `nil`: the file could
not be read, as after a lost connection, and that must not close valid tabs.

## What a tab gets

`DockContext` has the `dock` (`DockStore`), `clusterId`, `session`
(`ClusterSession`, with the `KubeClient`), `resources` (notifications,
messaging), `shell` (the proxy, for web sockets) and `storage`.

- `DockTab.extra` holds the fields of the stored tab besides `id`, `kind`,
  `title` and `pinned`. Use the names of the Electron app (`node`,
  `podTerminal`, `nodeDrain`), so that both apps read the same tabs.
- `context.storage.read(key)` and `write(value, for: key)` keep the data of the
  tabs in the local storage of the cluster (`FrameStorage`), under the Electron
  keys. Use it for every entry of that file.
- `createTab`, `selectTab`, `renameTab`, `closeTab`, `open` and `close` are on
  `DockStore`.

## Views come and go

The content view exists only while its tab is selected and the dock is open.
Keep a session, such as a terminal and its `NSView`, outside the view, keyed by
the tab id, and end it in `onClose`. A view that wants the keyboard makes itself
the first responder; the shortcuts of the dock stay active while the focus is
inside the dock.

## Shortcuts

Shift+Esc minimises, Cmd+W or Ctrl+W closes the selected tab, Ctrl+. and Ctrl+,
go to the next and previous tab. They work only while the focus is in the dock:
after a click in it, or with a responder inside it. Otherwise the keys go where
they went before. Cmd+Shift+W always closes the window.
