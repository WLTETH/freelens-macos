# Native bridge

The sidecar side of the control channel between the native macOS app and the
headless sidecar. The wire protocol is in `macos/contract/protocol.md`; this
file says which channels the sidecar has and how the sidecar lives and ends.
Everything here runs in the headless sidecar only. The Electron app does not
start the control channel.

## Start

When the application is loaded, the sidecar starts the control channel on
`127.0.0.1` with a port the system picks and a token of 32 random bytes. When
it was started with the argument `--handshake-fd=3`, it then writes the
handshake to file descriptor 3 and closes it. Without the argument it writes
nothing: file descriptor 3 is then whatever the process opened first, which can
be a pipe of libuv or Chromium. It also writes only when file descriptor 3 is a
pipe. When it cannot write, it logs the error, without the token, and keeps
running.

## Channels

A `request`, `message` or `subscribe` frame names a channel. The sidecar looks
for it in this order.

**Request:**

1. a channel of the native bridge (below);
2. a typed request channel or sync request channel of main, which gets the
   `payload` as its request;
3. a handler of `ipcMain.handle`, such as `cluster:shell-api`. Such a handler
   takes a list of arguments: the elements of `payload` when it is an array,
   or else `payload` alone. For example, `cluster:shell-api` takes
   `["<cluster id>", "<tab id>"]`.

Anything else gets `channel-not-found`.

**Message:** the typed message channel listeners of the name, which get the
`payload`, or else the `ipcMain.on` listeners of the name, which get the
arguments as above. With neither, the app gets an `error` frame with
`channel-not-found`.

**Subscription:** a channel of the native bridge, or else any channel name. For
any channel name, the subscription gets each message that main sends on it: an
`event` with the message of a typed message channel, or an `event` with the
list of arguments of a `broadcastMessage`, such as
`cluster:<id>:connection-update`. The sidecar cannot know beforehand which
names main sends on, so it accepts every name except the empty one.

Every answer and every event is plain JSON: the sidecar turns observables into
plain data. A result of `undefined` is `null`.

### Channels of the native bridge

| Channel                  | Frame     | Payload or event                                                                                                                                                                                                                                                                                                                                                                   |
| ------------------------ | --------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `catalog-entities`       | subscribe | All catalog entities of main, as the renderer gets them, at once and on each change.                                                                                                                                                                                                                                                                                               |
| `application-menu`       | subscribe | The top-level menus of the application menu, at once and on each change. An item has `kind`: `submenu` (`id`, `label`, optional `role`, `children`), `action` (`id`, optional `label`, `shortcut`, `visible: false`), `os-action` (`role`, optional `label`, `shortcut`, `visible: false`) or `separator`. A role is an Electron menu role and a shortcut an Electron accelerator. |
| `application-menu:click` | request   | `{ "id": "<id of an action item>" }`. Runs the action and answers `null`.                                                                                                                                                                                                                                                                                                          |
| `navigate`               | subscribe | Each navigation that the sidecar gets, such as the one of a menu item, the tray or `navigate` of an extension, as `{ "url": "<path>" }`. For an extension the path is `/extension/<id>[/<page>]` with the parameters as text in the query. The app opens the page. Nothing is sent for a navigation before the app subscribes.                                                     |
| `tray-menu`              | subscribe | The visible items of the tray menu as a flat list in their order, at once and on each change. An item has `id`, `parentId` (`null` at the top), `enabled`, and optional `label`, `tooltip` and `separator`.                                                                                                                                                                        |
| `tray-menu:click`        | request   | `{ "id": "<id of a tray item>" }`. Runs the action of an enabled item and answers `null`.                                                                                                                                                                                                                                                                                          |

The Helm channels answer with `{ "callWasSuccessful": true, "response": … }` or
`{ "callWasSuccessful": false, "error": "<text of Helm>" }`, as the typed request
channels do. They do what the `/v2/charts` and `/v2/releases` routes of main do.
`list-helm-releases` and `get-helm-release` are typed request channels of main
and need no entry here. Their sample answers, and those of the channels below,
are in `macos/contract/fixtures/helm/`.

| Channel                | Payload                                                                    | Response                                                                   |
| ---------------------- | -------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| `helm:charts`          | `{}`                                                                       | table of repository, chart name, list with the newest version of the chart |
| `helm:chart-versions`  | `{ repo, chart }`                                                          | the versions of the chart                                                  |
| `helm:chart-readme`    | `{ repo, chart, version? }`                                                | the readme as text                                                         |
| `helm:chart-values`    | `{ repo, chart, version? }`                                                | the default values as text                                                 |
| `helm:release-history` | `{ clusterId, name, namespace }`                                           | the revisions of the release                                               |
| `helm:release-values`  | `{ clusterId, name, namespace, all? }`                                     | the values as YAML text                                                    |
| `helm:install`         | `{ clusterId, chart, version, namespace, values, name?, forceConflicts? }` | `{ log, release: { name, namespace } }`                                    |
| `helm:update`          | `{ clusterId, name, namespace, chart, version, values, forceConflicts? }`  | `{ log, release }`                                                         |
| `helm:rollback`        | `{ clusterId, name, namespace, revision }`                                 | `null`                                                                     |
| `helm:delete`          | `{ clusterId, name, namespace }`                                           | the text of Helm                                                           |

### Channels of the extension host

The app relays these for the frame contexts of the extension host, which
`freelens/src/extension-host/README.md` describes. `frame` is `root` or the id
of a cluster. A value is `{ "text": "…" }` in the encoding of
`common/extension-host/structured-clone-json.ts`, or
`{ "parts": "<id>", "count": <n> }` when it is longer than one part. An answer
with a value is `{ "value": … }`, or `{ "error": "<text>" }` when the handler
failed.

| Channel                    | Frame     | Payload or event                                                                                                                                                                                                                                                        |
| -------------------------- | --------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `extension-host:messages`  | subscribe | Each message of main to a frame, as `{ "frame", "channel", "args": <value> }`. When the subscription ends, all frames close.                                                                                                                                            |
| `extension-host:open`      | request   | `{ "frame" }`. Starts a frame, and closes one that runs under the id. Answers `platform`, `arch`, `resourcesPath`, `cwd` and `env`, with the few variables that the host reads.                                                                                         |
| `extension-host:close`     | request   | `{ "frame" }`.                                                                                                                                                                                                                                                          |
| `extension-host:post`      | request   | `{ "frame", "posts": [{ "seq", "kind", "channel", "args" }] }`. `kind` is `listen`, `unlisten` or `send`. A `seq` that main has seen is skipped.                                                                                                                        |
| `extension-host:invoke`    | request   | `{ "frame", "channel", "args": <value> }`. Calls the handler of `ipcMain.handle`.                                                                                                                                                                                       |
| `extension-host:sync`      | request   | `{ "frame", "before": [<post>], "channel", "args": <value> }`. Takes the posts, calls the listeners of `ipcMain.on` and answers the `returnValue` of the event.                                                                                                         |
| `extension-host:part`      | request   | `{ "frame", "parts": "<id>", "index", "data" }`. One part of a value that a later request names.                                                                                                                                                                        |
| `extension-host:take-part` | request   | `{ "frame", "parts": "<id>", "index" }`. Answers one part of a value of main. The last one ends it.                                                                                                                                                                     |
| `extension-host:read-file` | request   | `{ "url", "offset" }`. Answers `status`, `contentType`, `size` and up to 4 MiB of `data` as base64, for a `freelens-app:` URL from the bundle of the extension host, and for a `freelens-extension:` URL from the folder of an enabled extension. Nothing else is read. |

The event of a handler is a stand-in. Its `sender.send` and `reply` go to the
root frame. `processId` is always -1, and `frameId` is a number of the frame in
main only.

To add a channel of the native bridge, register an injectable of
`nativeBridgeChannelInjectionToken`.

## End

The sidecar ends with the native app:

- on SIGTERM, SIGINT or SIGHUP. Electron handles these signals itself and
  quits, and its handlers replace any `process.on` listener for them, so the
  sidecar acts on the `before-quit` event of the quit, which every quit has;
- when its parent process changes, which means that the native app is gone,
  even when it was killed outright. It checks every second, and then quits
  itself, unless a quit is already in progress.

When it stops, it sends SIGHUP to the shells of the terminal. The quit closes
the control channel with 4500. node-pty starts each shell in a session of its
own, so the shells are not in the process group that the native app signals;
the sidecar stops them itself, when it quits and before it exits on an
uncaught exception. If the quit has not finished 4 seconds later, before the
native app sends SIGKILL, the sidecar sends SIGKILL to its own process group,
which also ends the Kubernetes proxies and the port forwards.

The checks above run on the main loop, and a blocked main loop stops them. A
watchdog thread also checks the parent process every second, and sends SIGKILL
to the process group 5 seconds after the parent process changed, if the
sidecar still runs then. A sidecar that does not lead a process group, such as
one started by hand, kills only itself.

An uncaught exception writes one line to standard error synchronously and
exits with code 1.

The sidecar keeps its data in the data directory of the Electron app, so both
see the same clusters and preferences. When another Freelens, such as the
Electron app, holds the single-instance lock of that directory, the sidecar
exits at start with code 75 (`sidecarAlreadyRunningExitCode`), before the
handshake. The native app does not start it again for that code, and says that
Freelens already runs.
