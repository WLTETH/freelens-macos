/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// Loads the built fixture extension into the extension host, and plays the
// native app: what the host sends is written to `macos/contract/extension-host`
// as the fixtures that the Swift side decodes.

import { existsSync } from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { KubeObject } from "@freelensapp/kube-object";
import { act, fireEvent, waitFor } from "@testing-library/react";
import { computed, observable } from "mobx";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import directoryForUserDataInjectable from "../../common/app-paths/directory-for-user-data/directory-for-user-data.injectable";
import apiManagerInjectable from "../../common/k8s-api/api-manager/manager.injectable";
import isFlatpakPackageInjectable from "../../common/vars/is-flatpak-package.injectable";
import extensionInjectable from "../../extensions/extension-loader/extension/extension.injectable";
import { LensRendererExtension } from "../../extensions/lens-renderer-extension";
import { buildVersionInitializable } from "../../features/vars/build-version/common/token";
import { installExtensionApiGlobals } from "../../test-utils/install-extension-api-globals";
import catalogEntityRegistryInjectable from "../api/catalog/entity/registry.injectable";
import { MenuItem } from "../components/menu";
import { renderFor } from "../components/test-utils/renderFor";
import extensionShouldBeEnabledForClusterFrameInjectable from "../extension-loader/extension-should-be-enabled-for-cluster-frame.injectable";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import navigateInjectable from "../navigation/navigate.injectable";
import currentlyInClusterFrameInjectable from "../routes/currently-in-cluster-frame.injectable";
import { expectToMatchFixture } from "./__tests__/contract-fixture";
import { registerExtensionHost, startExtensionHost } from "./extension-host";
import { HostSurface } from "./host-surface";

import type { DiContainer } from "@ogre-tools/injectable";

import type { InstalledExtension } from "../../extensions/installed-extension";
import type { FrameToNativeMessage, NativeToFrameMessage } from "./native-messages";

const directory = path.dirname(fileURLToPath(import.meta.url));
const fixtureBundlePath = path.resolve(directory, "../../../../fixture-extension/dist/renderer.js");

const installed = (name: string): InstalledExtension => ({
  id: name,
  absolutePath: "/irrelevant",
  manifestPath: "/irrelevant/package.json",
  isManaged: true,
  isVerified: true,
  manifest: { name, version: "2.0.0", renderer: "./dist/renderer.js", engines: { freelens: "^2.0.0" } },
  isCompatible: true,
  isEnabled: true,
});

const example = {
  apiVersion: "fixture.freelens.app/v1alpha1",
  kind: "FixtureExample",
  metadata: { name: "some-example", namespace: "default", uid: "some-uid", resourceVersion: "1" },
  spec: { title: "Some title" },
};

const Text = ({ text }: { text: string }) => <span>{text}</span>;

/** One registration of every field of C6. */
class EveryField extends LensRendererExtension {
  title = observable.box("Status");
  clicked = vi.fn();

  globalPages = [{ id: "page", components: { Page: () => <Text text="Global page" /> } }];
  clusterPages = [{ components: { Page: () => <Text text="Cluster page" /> } }];
  clusterPageMenus = [
    { id: "menu", title: "Menu", components: { Icon: () => <i>icon</i> } },
    { id: "child", parentId: "menu", target: { pageId: "page" }, title: <b>Child</b>, components: {}, orderNumber: 5 },
  ];
  clusterFrameComponents = [
    { id: "component", Component: () => <Text text="No box" />, shouldRender: computed(() => true) },
  ];
  appPreferences = [
    {
      title: "Preference",
      components: { Input: () => <Text text="Input" />, Hint: () => <Text text="Hint" /> },
    },
  ];
  appPreferenceTabs = [{ id: "tab", title: "Tab" }];
  entitySettings = [
    {
      id: "settings",
      kind: "KubernetesCluster",
      apiVersions: ["entity.k8slens.dev/v1alpha1"],
      title: "Settings",
      components: { View: () => <Text text="View" /> },
    },
  ];
  statusBarItems = [{ item: () => <Text text={this.title.get()} /> }];
  topBarItems = [{ components: { Item: () => <Text text="Top" /> } }];
  kubeObjectDetailItems = [
    { kind: "Pod", apiVersions: ["v1"], priority: 10, components: { Details: () => <Text text="Details" /> } },
  ];
  kubeObjectMenuItems = [
    {
      kind: "Pod",
      apiVersions: ["v1"],
      components: {
        MenuItem: ({ object }: { object: KubeObject }) => (
          <MenuItem icon="bug_report" onClick={() => this.clicked(object.getName())}>
            Inspect
          </MenuItem>
        ),
      },
    },
  ];
  kubeObjectHandlers = [
    {
      kind: "Pod",
      apiVersions: ["v1"],
      onContextMenuOpen: ({ menuItems }: any) => {
        menuItems.push({ title: "First", icon: "star", onClick: (object: KubeObject) => this.clicked(object) });
        setTimeout(() => menuItems.push({ title: "Later", icon: "star", onClick: () => {} }));
      },
    },
  ];
  kubeWorkloadsOverviewItems = [{ priority: 60, components: { Details: () => <Text text="Overview" /> } }];
  commands = [{ id: "command", title: () => "Command", action: this.clicked }];
  welcomeMenus = [{ title: () => "Welcome", icon: "home", click: this.clicked }];
  catalogEntityDetailItems = [
    {
      kind: "KubernetesCluster",
      apiVersions: ["entity.k8slens.dev/v1alpha1"],
      components: { Details: () => <Text text="Entity" /> },
    },
  ];
  additionalCategoryColumns = [
    {
      id: "column",
      group: "entity.k8slens.dev",
      kind: "KubernetesCluster",
      titleProps: { title: "Column" },
      renderCell: (entity: any) => <Text text={`cell of ${entity.getName()}`} />,
      sortCallback: (entity: any) => entity.getName(),
      searchFilter: (entity: any) => [entity.getName(), "x"],
    },
  ];
  customCategoryViews = [
    {
      group: "entity.k8slens.dev",
      kind: "KubernetesCluster",
      priority: 10,
      components: { View: ({ category }: any) => <Text text={category.metadata.name} /> },
    },
  ];
  customResources = [
    class extends KubeObject {
      static readonly kind = "Example";
      static readonly crd = { apiVersions: ["example.com/v1"], plural: "examples" };
    },
  ];
  customResourceColumns = [
    {
      kind: "Example",
      apiVersions: ["example.com/v1"],
      columns: { Shown: { Render: () => <Text text="Shown" /> }, Hidden: { hidden: true as const } },
    },
  ];
}

describe("the extension host", () => {
  let di: DiContainer;
  let sent: FrameToNativeMessage[];
  let receive: (message: NativeToFrameMessage) => void;
  let stop: () => void;

  const last = <Type extends FrameToNativeMessage["type"]>(type: Type) =>
    sent.findLast((message) => message.type === type) as Extract<FrameToNativeMessage, { type: Type }> | undefined;
  const registrations = () => last("registrations")?.registrations ?? [];
  const register = async (extension: LensRendererExtension) => {
    const host = di.inject(extensionInjectable, extension);

    await act(async () => host.register());

    return host;
  };
  const send = (message: NativeToFrameMessage) => act(() => receive(message));
  const mount = (registration: string, component: string, subject = {}) =>
    send({ type: "mount", slot: "some-slot", group: "some-group", registration, component, subject });

  beforeEach(() => {
    di = getDiForUnitTesting();
    di.override(buildVersionInitializable.stateToken, () => "1.2.3");
    di.override(isFlatpakPackageInjectable, () => false);
    di.override(currentlyInClusterFrameInjectable, () => false);
    di.override(directoryForUserDataInjectable, () => "/some-directory-for-user-data");
    di.override(extensionShouldBeEnabledForClusterFrameInjectable, () => ({
      value: computed(() => true),
      pending: computed(() => false),
      invalidate: () => {},
    }));
    di.override(apiManagerInjectable, () => ({ getApiByKind: () => undefined }) as never);

    window.history.replaceState(null, "", "/");
    sent = [];
    registerExtensionHost(di, {
      nativeApp: {
        send: (message) => sent.push(message),
        listen: (listener) => {
          receive = listener;

          return () => {};
        },
      },
      clusterId: undefined,
      origin: "http://localhost:3000",
      requestHeader: { name: "x-some-header", value: "some-value" },
    });
    installExtensionApiGlobals();
    stop = startExtensionHost(di);
  });

  afterEach(() => stop());

  describe("given the fixture extension", () => {
    let fixture: any;
    let extension: LensRendererExtension;

    beforeEach(async () => {
      if (!existsSync(fixtureBundlePath)) {
        throw new Error(
          `Run \`pnpm --filter @freelensapp/fixture-extension build\` first; expected ${fixtureBundlePath}`,
        );
      }

      fixture = await import(/* @vite-ignore */ pathToFileURL(fixtureBundlePath).href);
      fixture.setStatusBarItemVisible(true);
      extension = new fixture.default(installed("freelens-fixture-extension"));
    });

    it("sends its registrations to the native app", async () => {
      await register(extension);

      expectToMatchFixture("fixture-extension.json", sent);
    });

    it("sends a new snapshot when an observable of the extension changes, so both have one mobx", async () => {
      await register(extension);
      await act(async () => fixture.setStatusBarItemVisible(false));

      expect(registrations().find(({ field }) => field === "statusBarItems")?.data).toMatchObject({ visible: false });
    });

    it("takes the registrations back when the extension is disabled", async () => {
      const host = await register(extension);

      await act(async () => host.deregister());

      expect(registrations()).toEqual([]);
    });

    it("renders a component into a slot, which keeps its state through updates", async () => {
      await register(extension);

      const rendered = renderFor(di)(<HostSurface />);

      mount("freelens-fixture-extension:statusBarItems:0", "Item");
      fireEvent.click(rendered.getByTestId("fixture-status-bar-item"));
      send({
        type: "layout",
        groups: [{ id: "some-group", clip: { x: 10, y: 20, width: 300, height: 30 }, offset: { x: 0, y: 5 } }],
        slots: [{ slot: "some-slot", x: 1, y: 2, width: null, height: 20 }],
        occluders: [{ x: 10, y: 20, width: 100, height: 30 }],
      });
      send({ type: "scroll", group: "some-group", offset: { x: 0, y: 8 } });

      const slot = rendered.container.querySelector<HTMLElement>("[data-slot]")!;
      const group = rendered.container.querySelector<HTMLElement>("[data-slot-group]")!;

      expect(rendered.getByTestId("fixture-status-bar-item").textContent).toBe("fixture:1");
      expect(slot.style).toMatchObject({ left: "1px", top: "2px", height: "20px" });
      expect(group.style).toMatchObject({ left: "10px", top: "20px", width: "300px" });
      expect((group.firstChild as HTMLElement).style.transform).toBe("translate(0px, -8px)");

      send({ type: "unmount", slot: "some-slot" });
      expect(rendered.queryByTestId("fixture-status-bar-item")).toBeNull();
    });

    it("renders details for the object of a slot, and for the next one", async () => {
      await register(extension);

      const rendered = renderFor(di)(<HostSurface />);

      mount("freelens-fixture-extension:kubeObjectDetailItems:0", "Details", { object: example });
      expect(rendered.getByTestId("fixture-example-details").textContent).toBe("Some title");

      send({ type: "update", slot: "some-slot", subject: { object: { ...example, spec: { title: "Other" } } } });
      expect(rendered.getByTestId("fixture-example-details").textContent).toBe("Other");
    });

    it("renders a slot that the app mounted before the extension registered", async () => {
      const rendered = renderFor(di)(<HostSurface />);

      mount("freelens-fixture-extension:statusBarItems:0", "Item");
      expect(rendered.queryByTestId("fixture-status-bar-item")).toBeNull();

      await register(extension);
      expect(rendered.getByTestId("fixture-status-bar-item")).toBeTruthy();
    });
  });

  describe("given an extension with every field", () => {
    let extension: EveryField;

    const pod = {
      apiVersion: "v1",
      kind: "Pod",
      metadata: { name: "some-pod", namespace: "default", uid: "some-uid", resourceVersion: "1" },
    };
    const itemsOf = (source: string) =>
      sent.findLast((message) => message.type === "menu-items" && message.source === source);

    beforeEach(() => {
      extension = new EveryField(installed("every-field"));
      act(() =>
        di.inject(catalogEntityRegistryInjectable).updateItems([
          {
            apiVersion: "entity.k8slens.dev/v1alpha1",
            kind: "KubernetesCluster",
            metadata: { uid: "some-cluster", name: "some cluster", labels: {} },
            spec: { kubeconfigPath: "", kubeconfigContext: "" },
            status: { phase: "connected" },
          },
        ]),
      );
    });

    it("sends the data of every field", async () => {
      await register(extension);
      await act(async () => {
        di.inject(catalogEntityRegistryInjectable).activeEntity = "some-cluster";
      });

      expect(new Set(registrations().map(({ field }) => field)).size).toBe(20);
      expectToMatchFixture("every-field.json", [last("registrations")]);
    });

    it("keeps the other registrations when one throws", async () => {
      extension.welcomeMenus = [
        {
          title: () => {
            throw new Error("wrong");
          },
          icon: "home",
          click: extension.clicked,
        },
      ];
      await register(extension);

      const fields = registrations().map(({ field }) => field);

      expect(fields).not.toContain("welcomeMenus");
      expect(fields).toContain("commands");
    });

    it("keeps two registrations with the same id apart", async () => {
      extension.commands = [...extension.commands, ...extension.commands];
      await register(extension);

      expect(registrations().flatMap(({ id, field }) => (field === "commands" ? [id] : []))).toEqual([
        "every-field:commands:command",
        "every-field:commands:command:1",
      ]);
    });

    it.each([
      ["clusterPageMenus:child", "Title", {}, "Child"],
      ["globalPages:page", "Page", {}, "Global page"],
      ["additionalCategoryColumns:0", "Cell", { entityId: "some-cluster" }, "cell of some cluster"],
      [
        "customCategoryViews:0",
        "View",
        { category: { group: "entity.k8slens.dev", kind: "KubernetesCluster" } },
        "Clusters",
      ],
    ])("renders %s", async (id, component, subject, text) => {
      const rendered = renderFor(di)(<HostSurface />);

      await register(extension);
      mount(`every-field:${id}`, component, subject);

      expect(rendered.getByText(text)).toBeTruthy();
    });

    it("renders nothing for an entity that is not there", async () => {
      const rendered = renderFor(di)(<HostSurface />);

      await register(extension);
      mount("every-field:additionalCategoryColumns:0", "Cell", { entityId: "other" });

      expect(rendered.container.querySelector("[data-slot]")?.childElementCount).toBe(0);
    });

    it("calls a callback, and answers the error of one that fails", async () => {
      await register(extension);

      const call = async (callback: string, subject = {}) => {
        send({ type: "call", id: callback, registration: "every-field:commands:command", callback, subject });
        await waitFor(() => expect(last("result")?.id).toBe(callback));

        return last("result")?.error;
      };

      expect(await call("action", { entityId: "some-cluster" })).toBeNull();
      expect(extension.clicked.mock.lastCall?.[0].entity.getName()).toBe("some cluster");
      expect(await call("other")).toContain('no "other"');
    });

    it("sends the items of an open menu as they come, and clicks them", async () => {
      renderFor(di)(<HostSurface />);
      await register(extension);
      send({ type: "open-menu", menu: "some-menu", object: pod });

      await waitFor(() =>
        expect(itemsOf("every-field:kubeObjectMenuItems:0")).toEqual({
          type: "menu-items",
          menu: "some-menu",
          source: "every-field:kubeObjectMenuItems:0",
          items: [{ id: "1", title: "Inspect", disabled: false, icon: { material: "bug_report" } }],
        }),
      );
      await waitFor(() =>
        expect(itemsOf("kubeObjectHandlers")).toMatchObject({ items: [{ title: "First" }, { title: "Later" }] }),
      );

      send({
        type: "click-menu-item",
        menu: "some-menu",
        source: "every-field:kubeObjectMenuItems:0",
        item: "1",
      });

      expect(extension.clicked).toHaveBeenCalledExactlyOnceWith("some-pod");
      expect(document.querySelector(".MenuItem")).toBeNull();
    });
  });

  describe("the route", () => {
    const url = () => `${location.pathname}${location.search}`;
    const navigations = () => sent.filter(({ type }) => type === "navigate" || type === "go");

    it("applies a navigation at once and sends it to the app, whose answer changes nothing", () => {
      di.inject(navigateInjectable)("/extension/some?a=b");

      expect(url()).toBe("/extension/some?a=b");
      expect(navigations()).toEqual([{ type: "navigate", action: "push", url: "/extension/some?a=b", state: null }]);

      const { length } = window.history;

      send({ type: "route", action: "push", url: "/extension/some?a=b", state: null });
      expect(window.history.length).toBe(length);
      expect(navigations()).toHaveLength(1);
    });

    it("does not navigate to the current route", () => {
      di.inject(navigateInjectable)("/");

      expect(navigations()).toEqual([]);
    });

    it("mirrors the route of the app, with a popstate for back and forward only", () => {
      const onPopState = vi.fn();

      window.addEventListener("popstate", onPopState);
      send({ type: "route", action: "push", url: "/a", state: null });
      expect(url()).toBe("/a");
      expect(onPopState).not.toHaveBeenCalled();

      send({ type: "route", action: "pop", url: "/b", state: '["o","x",1]' });
      window.removeEventListener("popstate", onPopState);

      expect(url()).toBe("/b");
      expect(window.history.state.usr).toEqual({ x: 1 });
      expect(onPopState).toHaveBeenCalledOnce();
      expect(navigations()).toEqual([]);
    });
  });

  it("closes what a click outside closes when the user presses native UI", () => {
    const listener = vi.fn();
    const events = ["pointerdown", "mousedown", "click"];

    events.forEach((event) => document.addEventListener(event, listener));
    send({ type: "pointer-down" });
    events.forEach((event) => document.removeEventListener(event, listener));

    expect(listener.mock.calls.map(([event]) => event.type)).toEqual(events);
  });
});
