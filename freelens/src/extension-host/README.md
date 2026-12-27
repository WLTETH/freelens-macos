# Extension host

The web bundle in which the native macOS app runs the renderer code of
extensions. The app opens one web view per frame context: a root one, and one
for each open cluster. Each has the container, the stores and the extension API
of the renderer of the Electron app, but no views of its own: the app shows
those, and tells the frame which component of an extension to render where.
[`macos/docs/extension-bridge.md`](../../../macos/docs/extension-bridge.md) has
the design. This file says how the parts work together and what the app has to
do.

## Parts

| Part                                                   | Does                                                                                           |
| ------------------------------------------------------ | ---------------------------------------------------------------------------------------------- |
| `relay.ts`                                             | gives the page its one port to the message handler of the app, from a content world of its own |
| `main.ts`, `frame.ts`, `connection.ts`                 | the entry: connects, reads the environment, and only then loads `host.ts`                      |
| `ipc-renderer.ts`                                      | the `ipcRenderer` of the frame, on the `extension-host:*` channels of the sidecar              |
| `host.ts`                                              | the start of the renderer, with the native app in the place of the views                       |
| `node/`                                                | stand-ins for the parts of Electron and Node that the renderer code of the host still uses     |
| `packages/core/src/renderer/extension-host/`           | registrations, slots, menus, overlays and the route                                            |
| `packages/core/src/common/extension-host/`             | the channels, the messages of the transport and the encoding of values                         |
| `packages/core/src/main/native-bridge/extension-host/` | the sidecar side: the IPC of the frames and the files                                          |

The bundle is a build of its own in `electron.vite.config.ts`, and goes to
`static/build/extension-host`. An import of a Node builtin without a stand-in
fails the build. `process` and `Buffer` exist in the modules of the bundle
only: an extension finds neither, nor `require`.

## What the app serves

The documents are `freelens-app://renderer.freelens.app/` and
`freelens-app://<cluster id>.renderer.freelens.app/`. The scheme handlers of
the app answer with `extension-host:read-file` of the sidecar, for
`freelens-app:` and `freelens-extension:` alike, and ask again from the next
offset until they have `size` bytes. In addition:

- a file of `freelens-extension:` needs `Access-Control-Allow-Origin` with the
  origin of the frame, or WebKit does not import it;
- `POST /host/sync` has the body `{ "channel", "payload" }`. The app sends the
  request to the sidecar and answers with status 200 and the `ok`, `payload` and
  `error` of the response. The page is blocked until then, so the app must not
  wait for the page meanwhile;
- `/k8s/<cluster id>/…` goes to the freelens-proxy, for the host
  `<cluster id>.renderer.freelens.app` with the rest of the path, with the
  bearer token of the proxy and its pinned certificate. The token never reaches
  the page.

The last two need the header that `start` names, with its random value, and an
`Origin` that is missing or is the one of the frame. Refuse everything else,
`OPTIONS` included.

The document applies the Electron script and image restrictions before loading
the host module. Monaco workers can use same-origin or blob URLs. Extensions
can embed HTTPS pages. Cluster contexts have separate web views. Keep the
native relay and privileged scheme requests restricted to the main frame.

## Native UI integration

The native app must present notifications, confirmation dialogs and the
command overlay. It must also host extension dock tabs and route terminal
`sendCommand` calls to the selected session. Loading the bundle alone does
not provide these controls.

## Start

1. The app subscribes to `extension-host:messages` once, before any frame
   opens.
2. It adds `relay.js` of the bundle as a user script at the start of the
   document, for the main frame only, and a message handler `extensionHost`,
   both in one private content world.
3. The page sends `hello`, and the app answers `start`.
4. The page checks `isSecureContext`, sends `extension-host:open`, loads the
   host and sends `ready`, and then `registrations` with each change of them.
   When something fails, it sends `failed` instead, and no extension loads.

The web view has to be in a window on the way. WebKit suspends a page that is
in none, and the start then stops halfway. The frame of a cluster loads its
extensions when the cluster is connected, as in the Electron app.

When the web view closes or its process ends, the app sends
`extension-host:close` with the id of the frame.

## Messages

Each message is one JSON text: from the page to the message handler, and from
the app as the argument of `receiveFromNativeApp` in the private content world.
The types are `FrameTransportMessage` and `NativeTransportMessage` in
`packages/core/src/common/extension-host/protocol.ts`, and
`FrameToNativeMessage` and `NativeToFrameMessage` in
`packages/core/src/renderer/extension-host/native-messages.ts`.
`macos/contract/extension-host` has an example of each, and the registrations
of the fixture extension and of an extension with every field.

The app takes a message only from the main frame and from the origin of the
frame, and applies the other rules of the "Security" section of the design,
such as the one that keeps the page on its origin.

- A `request` of the page goes to the sidecar only when its channel is one of
  `extension-host:open`, `post`, `invoke`, `part` and `take-part`, or `sync` on
  the synchronous path, and its `frame` is the id of this frame: `root` or the
  id of the cluster. The page runs code of extensions, so the app checks both.
- Requests go to the sidecar in the order in which they come. An event of
  `extension-host:messages` goes to the frame it names, in order with the
  responses.
- The channel `open-path-picking-dialog` of an `invoke` opens a dialog of the
  app, which the sidecar has no window for.
- A `registrations` message replaces the one before it.
- `mount` may come before the registration it names. The slot fills when the
  registration comes, and again when the extension is loaded anew.
- A `route` that answers a `navigate` of the page changes nothing there. `go`
  asks for a step in the history of the app, which answers with `pop`.
- `open-menu` renders the menu items of an object, and `menu-items` comes for
  each source as often as its items change. `NSMenu` closes before the action
  of an item runs, so send `close-menu` only when no `click-menu-item` follows.
- `pointer-down` tells the page that the user pressed native UI, which closes
  what a click outside it closes.
- `overlays` are the rectangles outside the slots in which the page needs the
  mouse: menus, dialogs, notifications.

## Tests

The tests compare the messages with `macos/contract/extension-host`. After a
change of the messages, build the fixture extension and write the files again:

```sh
pnpm --filter @freelensapp/fixture-extension build
UPDATE_CONTRACT_FIXTURES=1 pnpm vitest run packages/core/src/renderer/extension-host
pnpm biome check --write macos/contract
```
