/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { EventEmitter } from "node:events";
import {
  getMessageChannelListenerInjectable,
  getRequestChannelListenerInjectable,
  type MessageChannel,
  type RequestChannel,
  sendMessageToChannelInjectionToken,
} from "@freelensapp/messaging";
import { getInjectable } from "@ogre-tools/injectable";
import { observable, runInAction } from "mobx";
import { beforeEach, describe, expect, it, vi } from "vitest";
import appPathsStateInjectable from "../../common/app-paths/app-paths-state.injectable";
import directoryForUserDataInjectable from "../../common/app-paths/directory-for-user-data/directory-for-user-data.injectable";
import ipcMainInjectionToken from "../../common/ipc/ipc-main-injection-token";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import controlChannelHandlersInjectable from "./control-channel-handlers.injectable";
import { ChannelNotFoundError } from "./control-server";
import ipcMainInvokeHandlersInjectable from "./ipc-main-invoke-handlers.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import recordIpcMainInvokeHandlersInjectable from "./record-ipc-main-invoke-handlers.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { IpcMain } from "electron";
import type { Mock } from "vitest";

import type { AppPaths } from "../../common/app-paths/app-path-injection-token";
import type { ControlChannelHandlers } from "./control-server";

const someRequestChannel: RequestChannel<{ name: string }, string> = { id: "some-request-channel" };
const someMessageChannel: MessageChannel<string> = { id: "some-message-channel" };

class FakeIpcMain extends EventEmitter {
  readonly invokeHandlers = new Map<string, (...args: any[]) => unknown>();

  handle(channel: string, listener: (...args: any[]) => unknown) {
    if (this.invokeHandlers.has(channel)) {
      throw new Error(`Attempted to register a second handler for '${channel}'`);
    }

    this.invokeHandlers.set(channel, listener);
  }

  removeHandler(channel: string) {
    this.invokeHandlers.delete(channel);
  }
}

describe("forwarding the control channel to the channels of main", () => {
  let di: DiContainer;
  let ipcMain: FakeIpcMain;
  let handlers: ControlChannelHandlers;
  let messageHandler: Mock<(message: string) => void>;

  beforeEach(() => {
    di = getDiForUnitTesting();
    ipcMain = new FakeIpcMain();
    messageHandler = vi.fn();

    di.override(ipcMainInjectionToken, () => ipcMain as unknown as IpcMain);
    // Looking for a channel instantiates every request channel listener of main.
    di.override(directoryForUserDataInjectable, () => "/some-directory-for-user-data");
    di.override(appPathsStateInjectable, () => ({
      get: () => new Proxy({}, { get: (_target, name) => `/some-path/${String(name)}` }) as AppPaths,
      set: () => {},
    }));

    runInAction(() => {
      di.register(
        getRequestChannelListenerInjectable({
          id: "test",
          channel: someRequestChannel,
          getHandler:
            () =>
            async ({ name }) =>
              `hello ${name}`,
        }),
        getMessageChannelListenerInjectable({
          id: "test",
          channel: someMessageChannel,
          getHandler: () => messageHandler,
        }),
      );
    });

    handlers = di.inject(controlChannelHandlersInjectable);
  });

  describe("requests", () => {
    it("forwards a request to the typed request channel with its payload", async () => {
      expect(await handlers.request("some-request-channel", { name: "world" })).toBe("hello world");
    });

    it("forwards a request to an ipcMain.handle handler with the elements of an array payload as arguments", async () => {
      const handler = vi.fn((_event: unknown, clusterId: string, tabId: string) => `${clusterId}/${tabId}`);

      di.inject(ipcMainInvokeHandlersInjectable).set("cluster:shell-api", handler);

      expect(await handlers.request("cluster:shell-api", ["some-cluster", "some-tab"])).toBe("some-cluster/some-tab");
      expect(handler.mock.calls[0][0]).toEqual(expect.objectContaining({ frameId: undefined, sender: undefined }));
    });

    it("forwards a payload that is not an array to an ipcMain.handle handler as the only argument", async () => {
      const handler = vi.fn((..._args: unknown[]) => null);

      di.inject(ipcMainInvokeHandlersInjectable).set("some-legacy-channel", handler);
      await handlers.request("some-legacy-channel", "some-cluster");

      expect(handler.mock.calls[0].slice(1)).toEqual(["some-cluster"]);
    });

    it("answers with plain data, not observables", async () => {
      di.inject(ipcMainInvokeHandlersInjectable).set("observable", () => observable({ items: [1, 2] }));

      const result = await handlers.request("observable", null);

      expect(JSON.parse(JSON.stringify(result))).toEqual({ items: [1, 2] });
    });

    it("throws ChannelNotFoundError for a channel without a handler", async () => {
      await expect(handlers.request("no-such-channel", null)).rejects.toThrow(ChannelNotFoundError);
    });

    it("prefers a native bridge channel to a request channel of the same name", async () => {
      runInAction(() => {
        di.register(
          getInjectable({
            id: "some-native-channel",
            instantiate: () => ({ id: "some-request-channel", request: () => "native" }),
            injectionToken: nativeBridgeChannelInjectionToken,
          }),
        );
      });

      expect(await handlers.request("some-request-channel", { name: "world" })).toBe("native");
    });
  });

  describe("messages", () => {
    it("forwards a message to the listeners of the typed message channel", () => {
      handlers.message("some-message-channel", "some-message");

      expect(messageHandler).toHaveBeenCalledWith("some-message");
    });

    it("forwards a message to the ipcMain listeners of a channel without a typed listener", () => {
      const listener = vi.fn();

      ipcMain.on("catalog:init", listener);
      handlers.message("catalog:init", ["a", 1]);

      expect(listener.mock.calls[0].slice(1)).toEqual(["a", 1]);
    });

    it("throws ChannelNotFoundError for a channel without a listener", () => {
      expect(() => handlers.message("no-such-channel", null)).toThrow(ChannelNotFoundError);
    });

    it("does not send a message of the app back to the app's own subscription", () => {
      const emit = vi.fn();

      handlers.subscribe("some-broadcast", emit);

      expect(() => handlers.message("some-broadcast", null)).toThrow(ChannelNotFoundError);
      expect(emit).not.toHaveBeenCalled();
    });
  });

  describe("subscriptions", () => {
    it("sends each message that main sends on a typed message channel", () => {
      const emit = vi.fn();
      const send = di.inject(sendMessageToChannelInjectionToken);

      const stop = handlers.subscribe("some-message-channel", emit);

      send(someMessageChannel, "first");
      stop();
      send(someMessageChannel, "second");

      expect(emit.mock.calls).toEqual([["first"]]);
    });

    it("sends the argument list of each broadcast on a channel", () => {
      const emit = vi.fn();
      const stop = handlers.subscribe("cluster:some-id:connection-update", emit);

      ipcMain.emit("cluster:some-id:connection-update", {}, { level: "info", message: "ok" });
      stop();
      ipcMain.emit("cluster:some-id:connection-update", {}, "after stop");

      expect(emit.mock.calls).toEqual([[[{ level: "info", message: "ok" }]]]);
      expect(ipcMain.listenerCount("cluster:some-id:connection-update")).toBe(0);
    });

    it("uses a native bridge channel of the name", () => {
      const emit = vi.fn();

      runInAction(() => {
        di.register(
          getInjectable({
            id: "some-native-subscription",
            instantiate: () => ({
              id: "some-native-subscription",
              subscribe: (emitter: (payload: unknown) => void) => {
                emitter(observable({ value: 1 }));

                return () => {};
              },
            }),
            injectionToken: nativeBridgeChannelInjectionToken,
          }),
        );
      });

      handlers.subscribe("some-native-subscription", emit);

      expect(JSON.parse(JSON.stringify(emit.mock.calls))).toEqual([[{ value: 1 }]]);
    });

    it("throws ChannelNotFoundError for an empty channel name", () => {
      expect(() => handlers.subscribe("", vi.fn())).toThrow(ChannelNotFoundError);
    });
  });
});

describe("recording the handlers of ipcMain.handle", () => {
  it.each([
    { headless: true, recorded: true },
    { headless: false, recorded: false },
  ])("records them when headless is $headless", ({ headless, recorded }) => {
    const di = getDiForUnitTesting();
    const ipcMain = new FakeIpcMain();
    const handler = () => "result";

    di.override(isHeadlessSidecarInjectable, () => headless);
    di.override(ipcMainInjectionToken, () => ipcMain as unknown as IpcMain);
    di.inject(recordIpcMainInvokeHandlersInjectable).run();

    ipcMain.handle("some-channel", handler);

    const invokeHandlers = di.inject(ipcMainInvokeHandlersInjectable);

    expect(ipcMain.invokeHandlers.get("some-channel")).toBe(handler);
    expect(invokeHandlers.get("some-channel")).toBe(recorded ? handler : undefined);

    ipcMain.removeHandler("some-channel");

    expect(invokeHandlers.has("some-channel")).toBe(false);
    expect(ipcMain.invokeHandlers.has("some-channel")).toBe(false);
  });

  it("keeps the first handler when Electron refuses a second one", () => {
    const di = getDiForUnitTesting();
    const ipcMain = new FakeIpcMain();
    const first = () => "first";

    di.override(isHeadlessSidecarInjectable, () => true);
    di.override(ipcMainInjectionToken, () => ipcMain as unknown as IpcMain);
    di.inject(recordIpcMainInvokeHandlersInjectable).run();

    ipcMain.handle("some-channel", first);

    expect(() => ipcMain.handle("some-channel", () => "second")).toThrow();
    expect(di.inject(ipcMainInvokeHandlersInjectable).get("some-channel")).toBe(first);
  });
});
