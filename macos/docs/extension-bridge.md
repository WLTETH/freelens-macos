# Extension bridge design

This document is the design for the extension system in the native macOS app. It maps each renderer registration of [C6](../../docs/extensions/api.md#c6-registration-and-the-extension-instance) to a native slot. It also lists each change to the extension API contract that a WKWebView host forces. The list at the end, "Contract changes for approval", needs the approval of the maintainers before the host bundle is built.

This is a design only. It does not change code or extension behaviour.

Terms:

- **Sidecar**: the headless Electron main process. Extension main entries run there, as today.
- **Control channel**: the WebSocket between the Swift app and the sidecar (`macos/contract/protocol.md`).
- **Extension host bundle**: the web bundle that runs in each web view. It loads the renderer entries of extensions and the host's renderer API (`Renderer`, `Common`, the singletons of C3).
- **Frame context**: one JavaScript context that runs the extension host bundle. It replaces one Electron renderer frame.
- **Slot**: a place in the native UI where the output of a registration appears.

## The constraint that drives the design

Each WKWebView has its own JavaScript context. Two web views cannot share objects, a React tree or a mobx instance. A React component can only paint inside the web view that runs it.

Today, all registrations of one frame (the root frame, or the frame of one cluster) run in one context. A page, a status bar item and a details item of one extension share module state, mobx stores and one React tree. `ErrorBoundary` and `Animate` need the host's React tree (C5, "The generic components"). Extensions depend on this.

So the design keeps **one frame context per Electron frame**, and does not put each slot in its own web view. See "Rejected alternatives".

## Design

### Frame contexts

| Frame context   | Replaces                                       | Lifetime                                                    | Registrations it reads                                                                                                                                                                                                                       |
| --------------- | ---------------------------------------------- | ----------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Root context    | the root frame of the main window              | the life of the main window                                 | `globalPages`, `appPreferences`, `appPreferenceTabs`, `entitySettings`, `statusBarItems`, `topBarItems`, `welcomeMenus`, `catalogEntityDetailItems`, `additionalCategoryColumns`, `customCategoryViews`, `commands`, `protocolHandlers`      |
| Cluster context | the `<clusterId>.renderer.freelens.app` iframe | the same as the cluster iframe in Electron, one per cluster | `clusterPages`, `clusterPageMenus`, `clusterFrameComponents`, `kubeObjectDetailItems`, `kubeObjectMenuItems`, `kubeWorkloadsOverviewItems`, `kubeObjectHandlers`, `customResources`, `customResourceColumns`, `commands`, `protocolHandlers` |

The root context loads every enabled extension once. A cluster context loads only the enabled extensions whose `isEnabledForCluster` resolves to true for its cluster, as the cluster frame does today. Each context runs `onActivate` and keeps the instance until the extension is disabled or the context closes. This is the same instance count as in Electron today.

The native app has one main window, as the Electron app has. If the native app opens more windows later, each window gets its own root context. That multiplies extension instances, so it needs approval first.

### The overlay web view

Each frame context runs in one WKWebView. The web view is a **transparent overlay** above the native content of its area:

- The root overlay covers the content view of the main window.
- A cluster overlay covers the cluster area (cluster sidebar, main area, dock). Only the overlay of the visible cluster is shown. The others stay alive, as hidden cluster iframes do in Electron. WebKit throttles a web view that is hidden or out of the window, and sets `document.hidden`. So the host does not set `isHidden` and does not remove the web view: it keeps a background cluster overlay in the window with `alphaValue = 0`, no slot rectangles and hit testing off. If WebKit still throttles such a view, timers and animation frames of background cluster contexts run slower than in Electron; this is then listed as a change.

The overlay paints only inside slot rectangles. Native code reports the rectangle of each slot to the overlay. Outside the slots, the overlay is fully transparent and `hitTest(_:)` returns `nil`, so mouse events go to the native views below.

**Slot groups.** Each native scroll container that holds slots (the cluster sidebar, a list, a details panel, the preferences pane) is one slot group. Native code reports the visible rectangle of the group and its scroll offset. The overlay clips the group to that rectangle and moves it with one CSS `transform`. Slots inside a group use positions in the coordinates of the group, so a scroll changes one value per group, not one value per slot.

**Occluders.** Native views that must be above extension content in the same window (the details drawer that slides over a page, the dock when it grows) are reported as occluder rectangles. The overlay cuts them out of every slot group with `clip-path`.

**Size.** A slot with a native size (a page, a preferences row) gets its size from native layout. A slot with an intrinsic size (a status bar item, a menu item, a list cell, a details item) reports its content size to native code through a `ResizeObserver`, and native layout reserves that space.

**Portals.** Tooltips, menus, `Select` dropdowns, dialogs and notifications that extension code opens render in the overlay above everything, across the whole area of the overlay. They are not clipped to their slot.

**Toolbar.** The `NSToolbar` is not in the content view, so the root overlay cannot paint there. A `topBarItems` slot is a native placeholder `NSToolbarItem`. The root context renders the item into the overlay at the screen position of the placeholder, with the window's full-size content view, and the placeholder forwards mouse events to the overlay. This approach is verified first; see "Risks".

**Focus and keys.** When the user clicks into a slot, the overlay becomes first responder. Keys then go to the web content. Native shortcuts of the app menu still work, because the menu sees key equivalents first.

**Appearance.** The extension host bundle keeps the theme CSS custom properties (`docs/themes.md`) and the shared component classes. The native app sets the active theme on each frame context when it changes, so `Renderer.Theme.activeTheme` and `var(--…)` keep their current values. Extension content is content, so it gets no Liquid Glass. Native code draws the slot background with the theme's content color.

### Data slots

Some registrations hold data and callbacks, not React components. Native code shows these with native controls. The frame context runs the callbacks:

- The frame context sends a snapshot of the data to native code, and a new snapshot when a mobx value changes (for example `visible`, `enabled`, a `title` function).
- Native code calls a callback through the bridge with an ID and arguments. The frame context runs it and sends the result.
- Synchronous callbacks that native code needs at once (`sortCallback`, `searchFilter`, `isActive`) are computed in advance. The frame context computes them for each entity when the entity list changes, and sends the results with the snapshot.

### Message paths

| Path                                                                                              | Transport                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| ------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| frame context to native                                                                           | a `WKScriptMessageHandlerWithReply` registered in a private `WKContentWorld` only. A user script in that world, injected `forMainFrameOnly`, relays messages to and from the page world through a `MessageChannel`. See "Security".                                                                                                                                                                                                                                                               |
| native to frame context                                                                           | `callAsyncJavaScript(_:arguments:in:contentWorld:)` into the private world, which posts to the page world through the same `MessageChannel`. The host bundle runs in the page world, because extensions read `globalThis.FreelensExtensionApi` there.                                                                                                                                                                                                                                             |
| frame context to sidecar (`Renderer.Ipc`, request channels, `ExtensionStore` sync, `Credentials`) | the frame context sends to native, and native forwards on the control channel as `request`, `message` and `subscribe` frames                                                                                                                                                                                                                                                                                                                                                                      |
| extension files (`freelens-extension://`)                                                         | a `WKURLSchemeHandler` for the same scheme and the same URLs as today; native reads the files through the sidecar or from the install directory, with the MIME rules of C4                                                                                                                                                                                                                                                                                                                        |
| Kubernetes API from the frame context (`K8sApi.forCluster`, `KubeJsonApi`, watches)               | the scheme handler of the context's own document scheme. The host bundle sends each cluster request to a path under the context's own origin, `/k8s/<clusterId>/…`, in place of `https://<clusterId>.<authority>`, so every legitimate request is same-origin, from the root context and from every cluster context. The handler forwards it to the freelens-proxy for that cluster, with the pinned certificate and the bearer token of the handshake. The proxy token never enters the web view |

The bridge carries values with a tagged encoding of the structured clone types (`undefined`, `NaN`, `Infinity`, `-0`, `BigInt`, `Date`, `RegExp`, `Map`, `Set`, `ArrayBuffer`, typed arrays, `Error`, and cyclic references). Plain JSON cannot carry these, and `Renderer.Ipc` promises structured cloning today. See CC-3.

### Security

In Electron, only the frame that loads the host has `ipcRenderer`. A WKWebView exposes `window.webkit.messageHandlers` to every frame, cross-origin iframes included, and a link or an assignment to `location` can navigate the main frame of the overlay. Extensions embed remote pages in iframes. Without the controls below, such a page could send requests to any host request channel, and to the Kubernetes scheme, which adds the bearer token. The host must apply all of these controls:

1. **Private world only.** The reply handler is registered only in a private `WKContentWorld`, never in the page world. A user script in the private world, injected with `forMainFrameOnly: true`, gives the page world one end of a `MessageChannel` with `window.postMessage`, and relays on it. The host bundle accepts the port only from a `message` event whose `source === window` and whose `origin` is its own origin, and only the first such port. An iframe that posts its own port to the parent is ignored. Subframes get no relay.
2. **Check the sender.** The handler rejects a message unless `frameInfo.isMainFrame` is true and `frameInfo.securityOrigin` is the origin of that frame context.
3. **Keep the main frame on the host origin.** The `WKNavigationDelegate` allows a main-frame navigation only to the origin of the frame context. It sends an `http` or `https` URL to the system browser and drops every other URL. Subframes navigate as the web allows.
4. **Guard the Kubernetes path.** The Kubernetes path is served only under the origin of a frame context (see "Message paths"), so no legitimate request needs a preflight. The handler rejects a request under that path when its `Origin` header is present and is not the origin of a frame context. It also requires a per-context request header with a random value that only the host bundle knows, and it refuses every `OPTIONS` request. A cross-origin subframe therefore cannot reach the path, whether or not WebKit sends a preflight for a custom scheme.

### The sidecar side

Extension main entries stay in the sidecar. Main receives a message from a frame context through the control channel, not through `ipcRenderer`. The sidecar emits it on `ipcMain` with a stand-in event, so `Main.Ipc.listen` and `Main.Ipc.handle` keep working. See CC-4.

`Main.Ipc` broadcasts and the host's broadcasts to renderers go to every frame context through native code, in place of `webContents.send`.

## Slot map

| Registration (C6)            | Context        | Kind                    | Native slot                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ---------------------------- | -------------- | ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `globalPages`                | root           | component, native size  | The main area for the route `/extension/<name>/<id>`. The native route model has an "extension page" case that holds the extension ID, page ID and query.                                                                                                                                                                                                                                                                                                |
| `clusterPages`               | cluster        | component, native size  | The cluster main area for the cluster route of the page. The same route case, with the cluster ID.                                                                                                                                                                                                                                                                                                                                                       |
| `clusterPageMenus`           | cluster        | data plus components    | One row of the cluster sidebar `List`, with parent and child rows from `id` and `parentId`, in `orderNumber` order. The row is native (selection, disclosure, Liquid Glass sidebar). `title` (a React node) and `Icon` render in an intrinsic-size slot inside the row. `target` drives native navigation. `visible` comes in the snapshot.                                                                                                              |
| `clusterFrameComponents`     | cluster        | component, no box       | The root of the cluster overlay. Mounted while the cluster context lives, with no slot rectangle. What it renders through a portal (a dialog, a notification) shows in the overlay.                                                                                                                                                                                                                                                                      |
| `appPreferences`             | root           | components, native size | A row in the extension's tab of the native Preferences (or in the tab named by `showInPreferencesTab`). The native row shows `title`. `Input` and `Hint` render in two slots of the row.                                                                                                                                                                                                                                                                 |
| `appPreferenceTabs`          | root           | data                    | A native tab in Preferences, in `orderNumber` order, shown while `visible` is true. Its rows are the `appPreferences` items with its `id`.                                                                                                                                                                                                                                                                                                               |
| `entitySettings`             | root           | component, native size  | A native section in entity settings, grouped by `group` and ordered by `priority`, for entities of `kind` and `apiVersions`, and, when the registration has a `source`, only for entities whose `metadata.source` is equal to it. The section title is native. `View` renders in a slot of the section.                                                                                                                                                  |
| `statusBarItems`             | root           | component, intrinsic    | An item of the native status bar, on the side from `components.position` (right by default). `item` (legacy node or function) and `components.Item` render in a slot. `visible` comes in the snapshot.                                                                                                                                                                                                                                                   |
| `topBarItems`                | root           | component, intrinsic    | A placeholder `NSToolbarItem` after the native top bar items. See "Toolbar".                                                                                                                                                                                                                                                                                                                                                                             |
| `kubeObjectDetailItems`      | cluster        | component, intrinsic    | A section of the native details panel for objects of `kind` and `apiVersions`, ordered by `priority` among the native sections in the same way as today (C6 order rules). `Details` gets `object`. `visible` comes in the snapshot.                                                                                                                                                                                                                      |
| `kubeObjectMenuItems`        | cluster        | component, intrinsic    | The native object menu shows a native item for each registration. In the toolbar of the details panel (`toolbar: true`) and in the list row menu, the `MenuItem` renders in a slot. In an `NSMenu`, the frame context renders the `MenuItem` when the menu opens, and native code adds a native item with the text and icon it reads as soon as they arrive. A click calls the `onClick` of the rendered element. See CC-7.                              |
| `kubeWorkloadsOverviewItems` | cluster        | component, intrinsic    | A section of the native workloads overview, ordered by `priority`, shown while `visible` is true.                                                                                                                                                                                                                                                                                                                                                        |
| `commands`                   | both           | data plus callbacks     | Native command palette entries. `title`, `scope` and `isActive` come in the snapshot for the active entity. Selecting an entry calls `action` in the frame context; its `navigate` goes to the native router.                                                                                                                                                                                                                                            |
| `welcomeMenus`               | root           | data plus callback      | A native item of the welcome screen with `title` and `icon` (a Material icon name, drawn with the same icon font as today). A click calls `click`.                                                                                                                                                                                                                                                                                                       |
| `catalogEntityDetailItems`   | root           | component, intrinsic    | A section of the native catalog entity details panel for `kind` and `apiVersions`, ordered by `priority`.                                                                                                                                                                                                                                                                                                                                                |
| `additionalCategoryColumns`  | root           | data plus component     | A column of the native catalog table for `group` and `kind`. The header is native, from `titleProps.title`. Each visible cell is a slot for `renderCell(entity)` in the slot group of the table. Sort keys and search strings come in the snapshot.                                                                                                                                                                                                      |
| `customCategoryViews`        | root           | component, native size  | A view above or below the native catalog table for the category, by `priority` as today (below 50 above the table, others below). `View` gets `category`.                                                                                                                                                                                                                                                                                                |
| `kubeObjectHandlers`         | cluster        | callback                | When a native object menu opens (`menuWillOpen(_:)`), native code asks the frame context to run every `onContextMenuOpen` for the object, as today. The frame context observes `ctx.menuItems` (an `IObservableArray`) and sends each item (`title`, `icon`, `id`) as it is added, an item added after an `await` included. Native code adds each item to the open `NSMenu`. A click calls `onClick(object)`. Handlers do not run before the menu opens. |
| `customResources`            | cluster        | data                    | The native Custom Resources tree of the sidebar leaves out the listed group and plural pairs, with the rules of C6.                                                                                                                                                                                                                                                                                                                                      |
| `customResourceColumns`      | cluster        | data plus components    | In the native custom resource list and details: a `hidden` column is left out; a `Render` column has a slot per visible cell, in the slot group of the table, and a `DrawerItem`-style native row with a slot in the details. Sorting uses the raw value, as today. Errors fall back to the host's text, as today.                                                                                                                                       |
| `protocolHandlers`           | both, and main | callback                | Native code receives `freelens://` links and sends them to the sidecar, which routes them as today: to main handlers and to each frame context.                                                                                                                                                                                                                                                                                                          |
| `terminalShellEnvModifier`   | main           | callback                | Unchanged. It runs in the sidecar when a local shell opens.                                                                                                                                                                                                                                                                                                                                                                                              |

### Imperative renderer API

These members of `Renderer` change native state. The frame context forwards them to native code and keeps a mirror of the native state for reads:

| Member                                                                                                                            | Native target                                                                                                                 |
| --------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `Renderer.Navigation.navigate`, `LensRendererExtension#navigate`, `navigateToPreferences`, `isActiveRoute`, `createPageParam`     | the native router. Page parameters are the query of the native route, as they are the query of the frame URL today. See CC-5. |
| `Renderer.Navigation.showDetails`, `hideDetails`, `getDetailsUrl`, `getMaybeDetailsUrl`, `showEntityDetails`, `hideEntityDetails` | the native details panel                                                                                                      |
| `Renderer.Component.Notifications.*`, `notificationsStore`                                                                        | native notifications. A message that is a React node renders in a slot inside the native notification.                        |
| `Renderer.Component.ConfirmDialog.open`, `confirm`                                                                                | the native confirm dialog. A `message` that is a React node renders in a slot inside the dialog.                              |
| `Renderer.Component.createTerminalTab`, `terminalStore`, `terminalStore.sendCommand`, `TerminalStore`                             | the native dock terminal. `terminalStore` reads a mirror of the native tabs.                                                  |
| `Renderer.Component.logTabStore` and its `createPodTab`, `createWorkloadTab`, `renameTab`                                         | the native dock logs. `logTabStore` reads a mirror of the native tabs.                                                        |
| `Renderer.Component.CommandOverlay`                                                                                               | the native command palette. A component given to `open` renders in a slot inside the palette.                                 |
| `Main.Navigation.navigate`                                                                                                        | the native router, through the control channel                                                                                |

Components that extension pages render themselves (`KubeObjectListLayout`, `Table`, `Drawer`, `MonacoEditor`, `FilePicker`, `PathPicker` and the others of `Renderer.Component`) stay web components in the frame context. They look the same as today, not like the native views.

### Web view UI delegates

WKWebView does nothing for these web features unless a `WKUIDelegate` or a `WKNavigationDelegate` handles them. The host handles each one so it behaves as in the Electron app:

| Web feature                                   | Handler                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| --------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `window.open`, `<a target="_blank">`          | `webView(_:createWebViewWith:for:windowFeatures:)` and a navigation action with no target frame. An `http` or `https` URL opens in the system browser with `NSWorkspace.open`, as the migration guide promises. The delegate returns `nil`, so no web view window opens. Other URLs are dropped.                                                                                                                                                |
| `<input type="file">` (`FilePicker`)          | `webView(_:runOpenPanelWith:initiatedByFrame:completionHandler:)` shows an `NSOpenPanel` as a sheet on the main window, with the multiple selection and directory options of the input. `FilePicker` then gets `File` objects, as today.                                                                                                                                                                                                        |
| `alert`, `confirm`, `prompt`                  | the three `runJavaScript…Panel` methods show an `NSAlert` as a sheet on the main window.                                                                                                                                                                                                                                                                                                                                                        |
| `PathPicker` (`openPathPickingDialogChannel`) | Today the request goes to main, which calls `dialog.showOpenDialog`. The sidecar has no window, so that panel would open without a parent, maybe behind the app. The native host answers this request channel itself with an `NSOpenPanel` sheet on the main window, and does not forward it to the sidecar. It keeps the rule of main: without a `defaultPath`, the panel opens in the directory the user last used, or in the home directory. |

## Contract changes in detail

**Scope.** Every change below applies to the macOS host only. The Electron app keeps shipping until the native app reaches parity, and every rule of `docs/extensions/api.md` stays true for it. So no "Document change" edits a rule for the Electron app. Each one adds a "macOS host" note under the contract section, and the Electron text stays until the Electron renderer is removed.

Each item below names the contract section, what the contract says today, what the macOS host does, and what changes for an extension in the macOS host. "Forced" means no design of a WKWebView host can avoid it. "Avoidable" means the host can avoid it at a cost; the cost and the recommendation are given.

### CC-1. Node, Electron and `require` are gone from the renderer (C4) — forced

- **Today.** C4 gives renderer code no guarantee of Node or Electron, but they are reachable. `globalThis.require` works and logs a deprecation warning once per extension and module id.
- **macOS host.** WebKit has no Node and no Electron. `require`, `process`, `Buffer`, `global`, `__dirname`, `module`, `setImmediate` and every `node:` builtin do not exist. A call to `require` throws `ReferenceError`.
- **Effect.** An extension that still uses Node or Electron in its renderer entry fails to load, or fails when the code runs. The migration guide already gives a replacement for each use.
- **Document change.** Add a macOS host note to C4: "Renderer code has no Node and no Electron. `require` is not defined." In the migration guide, state that the `require` deprecation warning applies to the Electron app only.

### CC-2. The renderer `fetch` is WebKit's (C12) — forced

- **Today.** C12: "In the renderer the global `fetch` is Chromium's, with the window session's settings". The session uses the system proxy, with a bypass for local addresses.
- **macOS host.** The global `fetch` is WebKit's. It uses the macOS network settings: the system proxy and the system trust store. The host sets the proxy of the web view data store to match today's session (system proxy, local addresses direct). CORS applies as in Safari, with the frame context's origin (CC-6).
- **Effect.** A request that works in Chromium works in WebKit in nearly all cases. Differences are in edge cases of CORS, cookies and HTTP/3. A server that answered only Chromium's user agent can answer differently.
- **Document change.** Add a macOS host note to C12: the renderer `fetch` is WebKit's, with the system's proxy and trust settings. The Chromium text stays for the Electron app.

### CC-3. `Renderer.Ipc` and `Main.Ipc` arguments go through an encoding, with a size limit (C4, migration guide) — avoidable, recommended to avoid

- **Today.** The migration guide says a main handler "can return anything that survives structured cloning". Electron IPC applies structured cloning and has no small size limit.
- **macOS host.** Values go through the WebKit message handler, the Swift app and the control channel. A frame of the control channel has at most 16 MiB.
- **Recommendation.** The host bundle implements the tagged structured-clone encoding of "Message paths", and splits a large value across frames. Then the only change is: `ArrayBuffer` transfer lists and `MessagePort` objects are not supported. Electron IPC supports `MessagePort` only through `postMessage`, which `Renderer.Ipc` does not expose, so in practice nothing changes.
- **If not avoided.** Values become JSON: `Date` becomes a string, `Map`, `Set` and typed arrays become plain objects or arrays, `undefined` in an array becomes `null`, and a value above about 16 MiB fails.

### CC-4. The `event` of a `Main.Ipc.handle` handler is a stand-in (migration guide) — forced in part

- **Today.** `Main.Ipc.listen` already gets a stand-in event: `broadcastMessage` calls the listeners with `{ processId, frameId, sender, senderFrame }` all `undefined`. Only `Main.Ipc.handle` gets a real `Electron.IpcMainInvokeEvent`, whose `sender` is the `WebContents` of the window and whose `senderFrame`, `processId` and `frameId` are real. The migration guide says "`Main.Ipc` is unchanged, since main has Electron".
- **macOS host.** No `WebContents` sends the request. The `handle` event is a stand-in, like the `listen` event today. `listen` does not change.
- **Forced.** `senderFrame`, `processId` and `frameId` have no real value, and the stand-in is not a `WebContents`.
- **Avoidable, recommended.** The stand-in has a `sender.send(channel, ...args)` that behaves as Electron's: it sends the channel name unchanged, adds no prefix, and delivers the message to the root context (the main frame of the window), also when the request came from a cluster context. A handler that replies through `event.sender.send` then keeps working as today.
- **Effect.** A handler that reads only its arguments, or replies through `event.sender.send`, works. A handler that uses other members of `sender` or `senderFrame` does not.
- **Document change.** For the macOS host, state in the migration guide that only the arguments and `sender.send` of a `Main.Ipc.handle` event are guaranteed. Keep the Electron types, so no extension stops compiling.

### CC-5. Navigation does not use the browser history of the frame (C9) — avoidable, recommended to avoid

- **Today.** C9: `Renderer.Navigation.navigate(location)` pushes the location "onto the browser history of the frame the call runs in", and "the browser resolves a relative pathname against the current URL". Page parameters are the query of the frame URL. Extensions can read `window.location` and listen to `popstate`.
- **macOS host.** The route lives in the native router, not in the URL of the web view.
- **Recommendation: mirror the route.** The host mirrors each native route into the frame context with `history.pushState` (or `replaceState` for a replace), and dispatches `popstate` when the user goes back or forward in the native app. A `navigate` call in the frame context goes to the native router, which then mirrors the new route back. The browser resolves a relative pathname against the mirrored URL, as today. Then `window.location.pathname`, `search`, `hash` and `popstate` work as today, and nothing changes. Only `location.origin` changes (CC-6).
- **If not avoided.** `window.location`, `window.history`, `popstate` and `hashchange` do not show the app route, and an extension that reads them does not see app navigation.

### CC-6. The origin of renderer code and its web storage change (C4, Delivery) — forced in part

- **Today.** Extension renderer code runs in the document of the root frame or of `<clusterId>.renderer.freelens.app`. `localStorage`, `sessionStorage`, IndexedDB and cookies belong to that origin, in Electron's profile.
- **macOS host.** The documents of the frame contexts come from a custom scheme served by a `WKURLSchemeHandler`. The host keeps one origin for the root context and one per cluster, so the separation between clusters stays. Web storage is in a `WKWebsiteDataStore` per frame context.
- **Forced.** `location.origin` has another value. IndexedDB, Cache Storage and cookies that an extension wrote in Electron's profile start empty.
- **Avoidable, recommended.** The sidecar reads the `localStorage` of each Electron origin from Electron's profile once, and the host writes it into the matching frame context before the first extension loads. `sessionStorage` lasts for one session in both hosts, so nothing is lost there.
- **Effect.** Data in `Common.Store.ExtensionStore`, `Credentials` and `getExtensionFileFolder()` stays, because main keeps it. With the copy, `localStorage` stays too.
- **Document change.** Add a macOS host note to "Delivery" that names the document origins of the macOS host. Add to the migration guide, for both hosts: keep state in `ExtensionStore`, not in web storage.
- **To verify before the host bundle is built.** WebKit must treat the custom scheme as a secure context. Otherwise `crypto.randomUUID`, `crypto.subtle` and `navigator.clipboard` are missing, which breaks C4 ("what a browser page has … Web Crypto"). No public WebKit API marks a custom scheme as secure, and `http` and `https` cannot have a scheme handler. The fallback is a loopback origin, which WebKit treats as secure: the sidecar serves the documents and extension files from `https://127.0.0.1` on a local listener, with the pinned certificate accepted in the navigation delegate, or from `http://127.0.0.1`. The listener needs a per-context token and the same controls as "Security", and it moves the origin of CC-6 to a loopback origin.

### CC-7. Menu items in a native `NSMenu` show text and icon only (C6) — avoidable, decision needed

- **Today.** A `kubeObjectMenuItems` `MenuItem` is a React component that renders inside the host's React menu, so it can render any markup (a badge, a sub-menu, a confirm step).
- **macOS host.** A native `NSMenu` cannot hold web content. When the menu opens, the frame context renders the `MenuItem`, reads its text, its `Icon` and its `onClick`, and native code adds a native item to the open menu that calls the handler.
- **Effect.** A `MenuItem` that renders anything other than the usual `MenuItem` with an `Icon` and a text shows only its text. A nested menu or a control inside the item does not work in the context menu. In the details toolbar (`toolbar: true`) the item renders in a slot with full markup.
- **Alternative, no change.** Show the object menu as a popover drawn in the overlay, not as an `NSMenu`. This keeps full markup, but the object menu is then not a native menu for any object kind, built-in kinds included.
- **Decision for the user.** Approve the native menu with text and icon only, or keep the web popover menu.

### CC-8. Main's Electron UI APIs have no host window (C4) — forced

- **Today.** C4: "Main keeps both [Node and Electron]". Main code can use the host's `BrowserWindow`, `webContents`, `Menu`, `Tray`, `dialog` with the main window as parent, and `app.dock`.
- **macOS host.** The sidecar has no window, no menu, no tray and no Dock icon. Node and the non-UI Electron APIs (`safeStorage`, `powerMonitor`, `shell`, `app.getPath`, `net`, `session` for main's own requests) keep working.
- **Effect.** `BrowserWindow.getAllWindows()` and `webContents.getAllWebContents()` return no host window. A window an extension creates opens as a separate window without a Dock icon. A `dialog` has no parent window. `Menu.setApplicationMenu` and a new `Tray` have no effect on the native app. None of these is in the contract surface of C5.
- **Document change.** Add a macOS host note to C4: main keeps Node and the Electron APIs that need no window.

### CC-9. Document-wide events and the window around extension content (C4, C10) — forced

- **Today.** The whole window is one document. A `keydown` or `pointerdown` listener on `document` or `window` sees every key and click in the window. CSS `position: fixed` and the viewport cover the window, and host layout classes (`.MainLayout` and the others) are in the same document.
- **macOS host.** The document of a frame context sees only the events of its slots. A key goes to it only while focus is in extension content. A click on native UI does not reach it. The viewport is the area of the overlay. The host's own layout is native, so its layout classes are not in the document. The shared component classes of C10 stay.
- **Mitigation.** Native code sends a synthetic `pointerdown` to the document of the frame context when the user clicks native UI. A "click outside closes" pattern then keeps working.
- **Effect.** An extension shortcut bound on `document` works only while extension content has focus. Styles that target the host layout, which C10 does not include, do nothing.
- **Document change.** Add a macOS host note to C10: only the shared component classes and the theme custom properties exist in the document of renderer code.

### No change needed

These contracts keep their guarantee with this design. The host bundle and the native bridge must test them:

- C1, C13, C14: packaging, toolchain floors and versioning do not depend on the host.
- C2, C3, C8: the frame context assigns `FreelensExtensionApi` with the same members and singletons, one React and one mobx per context.
- C5: the namespace members stay. `Catalog.getAllClusters()` and `getClusterById()` stay observable, fed by sidecar events. `Credentials` and `ExtensionStore` go to main as today.
- C6: every field has a slot (see the slot map). The failure modes stay: the host logs and skips a field it cannot read.
- C7: the DI container stays in the host bundle.
- C10: the stylesheet next to the renderer entry is linked as today, from the same scheme. Tailwind and `flexbox.scss` stay out.
- C11: the declaration does not change.
- C12 for clusters: `K8sApi.forCluster` and `KubeJsonApi.forCluster` go through the freelens-proxy as today, from every context. Only the URL that the host bundle builds changes (a same-origin path with the cluster ID), which is not part of the contract.
- C15: `Main.Shell` runs in the sidecar, unchanged.

## Behaviour changes outside the contract

These are not in `docs/extensions/api.md`, but some extensions can depend on them:

- **DevTools.** Web Inspector replaces Chrome DevTools. The app enables `isInspectable` on frame contexts in development builds only.
- **Extension pages look like the web host, not like native views.** An extension page that renders `KubeObjectListLayout` looks like the Electron app. Native lists and details look native. This is visible to users, and it is the result of keeping extension UI unchanged.
- **Accessibility order.** VoiceOver reads overlay content as a web area inside the native window. The order of slot content among native elements follows the slot position. The accessibility pass checks it.
- **Performance.** Each visible list cell of `additionalCategoryColumns` and `customResourceColumns` is a slot. A list with many such cells costs more than in Electron, where the cell was part of one DOM.
- **Extension menu items appear after the menu opens.** Items of `kubeObjectMenuItems` and `kubeObjectHandlers` are added to the open `NSMenu` when the frame context sends them, a short time after the native items. An item that a handler adds after an `await` appears later, as it does in the Electron menu today.
- **Clipboard.** `navigator.clipboard.readText()` in WebKit shows the system "Paste" control before it returns. `writeText` needs a user action, as in Chromium.

## Rejected alternatives

- **One web view per slot.** Each slot gets its own context, so the page and the status bar item of one extension do not share state, `onActivate` runs once per slot, memory grows with the number of slots, and tooltips and menus are clipped to the slot. That breaks more of the contract (C2, C6, the shared React tree of C5) than the overlay does.
- **Render to images.** Render slots in a hidden web view and show snapshots in native views. Text input, hover, focus and animation do not work, and VoiceOver reads nothing useful.
- **Declarative-only extension UI.** Replace React components in registrations with data that native code renders. This removes most of `Renderer.Component` and breaks every extension.
- **JavaScriptCore without a web view.** Data slots would work, but no component could render.

## Risks

1. **Scroll sync.** The overlay must move slot groups in the same frame as native scrolling. The native bridge measures it in the details panel and the catalog table first. If the lag shows, a details panel with extension sections moves the whole panel content into the overlay.
2. **Toolbar items.** The placeholder approach for `topBarItems` is the least certain part. If it fails, `topBarItems` render in a strip below the toolbar, in the content view, and that is a change to report.
3. **Hit testing.** Slot rectangles must update before the next mouse event after layout changes. The native bridge tests clicks during a resize.
4. **Secure context of the custom scheme.** See CC-6.
5. **Cursors and tracking areas.** The overlay's tracking areas and cursor rectangles can override the cursors of the native views below it (a text cursor over a native field, a resize cursor on a split view). The overlay must limit its tracking areas and cursor updates to slot rectangles.
6. **Memory.** One web view per open cluster, as one iframe per cluster today. The native bridge measures it with the fixture extension and three clusters.

## Contract changes for approval

Each change applies to the macOS host only. The Electron app keeps today's contract.

| ID   | Contract        | Change                                                                                                      | Class                                                              |
| ---- | --------------- | ----------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| CC-1 | C4              | No Node, Electron or `require` in renderer code. `require` throws.                                          | forced                                                             |
| CC-2 | C12             | The renderer `fetch` is WebKit's, with the system proxy and trust settings.                                 | forced                                                             |
| CC-3 | migration guide | IPC values go through an encoding and are split into frames.                                                | avoidable; recommended: structured-clone encoding, no change       |
| CC-4 | migration guide | The `Main.Ipc.handle` event is a stand-in, with no real `senderFrame`, `processId` or `frameId`.            | forced; `sender.send` kept (recommended)                           |
| CC-5 | C9              | Navigation goes to the native router.                                                                       | avoidable; recommended: mirror the route into `history`, no change |
| CC-6 | C4, Delivery    | New document origins. IndexedDB, Cache Storage and cookies start empty.                                     | forced in part; `localStorage` copied (recommended)                |
| CC-7 | C6              | `kubeObjectMenuItems` in a native `NSMenu` show text and icon only.                                         | avoidable; choose: native menu, or web popover menu                |
| CC-8 | C4              | In main, Electron APIs that need a window have no host window.                                              | forced                                                             |
| CC-9 | C4, C10         | Document-wide key and click events see only extension content. Host layout classes are not in the document. | forced                                                             |
