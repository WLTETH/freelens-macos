# Resource page kit

The kit shows the objects of a cluster: a list page per kind, the details
panel, and the menu of an object. It ports `KubeObjectListLayout`,
`KubeObjectDetails` and `KubeObjectMenu` of the Electron app. The Events page
(`AppFeatures/Events/`) uses it and is the example to copy.

## Add a page

1. In your feature folder, describe the kind and its list:

   ```swift
   @MainActor
   enum ConfigMapsResources {
     static var kind: ResourceKind<ConfigMap> {
       ResourceKind(ConfigMap.self, details: { map, context in AnyView(ConfigMapDetails(map: map)) })
     }

     static var registrations: [ClusterResourceRegistration] {
       [
         .list(
           "/configmaps",
           ResourceList(kind: kind, title: "Config Maps", tableId: "configuration_configmaps", isConfigurable: true) {
             context in
             [.name(), .namespace(context: context), .text(id: "keys", title: "Keys") { $0.keys.joined(separator: ", ") }, .age()]
           })
       ]
     }
   }
   ```

2. Add one line to `ClusterResourcePages.swift`:

   ```swift
   ConfigMapsResources.registrations,
   ```

That is the only shared file a feature changes. The sidebar item already
navigates to the path; `ClusterPageProvider` shows the page of the longest
registered path that starts the path of the cluster page.

## The parts

| Type                              | Does                                                                                                                                                                                                                                                   |
| --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `ClusterResourceRegistration`     | `.list(path, list)` adds a list page and its kind. `.page(path) { context in … }` adds any view, for pages that are not one list (overviews, Helm). `.kind(kind)` adds a kind with no page, so that the details panel can show its objects. |
| `ResourceKind<T>`                 | The resource of the kind, its store options, its details sections, its extra menu items, its delete modes (`deletable`), whether it is editable and removable, `didDelete` (runs after a plain delete) and `removeRow` (replaces the delete of selected rows).  |
| `ResourceList<T>`                 | Title, `tableId` (the Electron `tableId`, which names the stored sort and hidden columns), columns, search filters, `searchPlaceholder`, `add`, default sort, `isConfigurable`, `defaultHiddenColumns`, `isSelectable`, and an `info` view after the count. |
| `ResourceColumn<T>`               | A column: id, title, widths, `sortKey`, content. Shortcuts: `.text`, `.name()`, `.namespace(context:)`, `.age()`, `.owners(context:)`.                                                                                                                 |
| `ResourceCells`                   | Shared cells: `text`, `status(_:tone:)`, `namespaceBadge`, `link(_:to:context:)`, `ownerLinks`.                                                                                                                                                         |
| `ResourceContext`                 | What a page, a column, a details section or a menu gets: the session, the frame, `showDetails`, `toggleDetails`, `hideDetails`, `navigate(toPage:)`, `filterByNamespace`, `link(kind:apiVersion:name:…)`, the confirmation and the action slots. |
| `ResourceStoreRegistry`           | `session.stores.store(of: T.self)` gives the one store of a kind in the cluster. `session.stores.watch(store)` loads it and keeps it current, following the selected namespaces, until `cancel()`. Use these instead of making stores. |
| `ResourceActionSlots`             | `cluster.resources.actions`: `edit`, `logs`, `shell`, `attach` and `portForward`. The dock and the port forward dialog set them; the menus of the kinds call them. Edit shows only once `edit` is set.                                                |
| `ResourceMetaSection`, `ResourceEventsSection`, `ResourceTimestampText` | The metadata and the events at the start and end of every details panel, and a time as "5m ago (date)".                                                                                                    |

## Search placeholder

The field shows "Search <title>..." by default. `resourceName` replaces the
title in that text. `searchPlaceholder` replaces all of it, for the lists whose
Electron header sets its own placeholder, such as "Search...".

## Add button and dialog

`add: ResourceAdd(help:) { context, close in … }` puts the add button in the
list and opens the view the closure returns as a sheet. `help` is the tooltip of
the button. Call `close()` when the dialog is done. The Resource Quotas and
Namespaces pages are examples. A dialog creates its object with
`context.session.client.create(…)`, which takes the body as raw JSON `Data`.

## Toolbar controls, row filter and failure text

`toolbar` puts a view at the start of the toolbar, next to the namespace
selector. `rowFilter` gets the context and returns a test that leaves objects
out of the list; it runs while the page renders, so state it reads from an
observable type updates the list. `failedToLoadMessage` replaces "Failed to load
items" in the table of a list that could not load. The definitions page of
`AppFeatures/CustomResources/` uses all three.

## Custom resources

`session.customResources` is the catalog of the custom resource definitions of
the cluster. `ClusterResources.kind(for:in:known:)` finds the kind of a link:
a registered kind first, else the kind of a custom resource that the catalog
(or, when the definitions cannot be listed, the discovery in
`ClusterState.knownResources`) knows. The details panel uses it, so a link to a
custom resource opens its details.

## Notifications and messaging

`context.resources.notifications` is the `NotificationStore` of the app, or
`nil` in a test. Show the result of an action with `showError(_:)`,
`showSuccess(_:)` or `showInfo(_:)`; send `ResourceErrors.message(error)` as the
text of an error. `context.resources.messaging` is the control channel of the
sidecar, `nil` until it is connected. Use it only for work that main does, such
as a request channel of the Electron app; the cluster API goes through
`context.session.client`.

## What the kit does for every list

- The table, search, sort and Columns menu of `ListLayout`, with the menu of
  each row in its context menu and in a last column.
- Loading, failed and empty states, the load errors as a warning icon, and an
  icon while the cluster does not answer the probe of its watches.
- The namespace selector in the toolbar for a namespaced kind.
- The sort is stored per cluster and table, as `table_settings` of the
  Electron frame storage. The hidden columns are stored in
  `preferences.hiddenTableColumns` of `lens-user-store`.
- The search text is kept per namespaces and list while the app runs; the
  link button shares one text among all lists (`persistentSearch`).
- A click on a row opens its details in the panel of the cluster; links to
  other objects open theirs. The panel shows the objects of registered kinds
  only, as the Electron drawer needs a store for the kind.
- Remove of the selected rows when `isSelectable` and the kind is removable.
  A kind that does more than a plain delete sets `removeRow`, and one that
  needs to react to a delete sets `didDelete`; the Namespaces kind does both.

## Details panel

`session.detailsLink` holds the self link of the object that shows, as the
`kube-details` parameter does. Any page of the cluster, the overview
included, shows the panel. It closes when the page changes. The panel shows:
the metadata, then the `details` of the kind, then the events of the object
(set `showsEvents: false` to leave them out).
