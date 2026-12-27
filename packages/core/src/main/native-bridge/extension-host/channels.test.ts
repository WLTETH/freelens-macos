/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { EventEmitter } from "node:events";
import { type MessageChannel, sendMessageToChannelInjectionToken } from "@freelensapp/messaging";
import { beforeEach, describe, expect, it, vi } from "vitest";
import appPathsStateInjectable from "../../../common/app-paths/app-paths-state.injectable";
import directoryForUserDataInjectable from "../../../common/app-paths/directory-for-user-data/directory-for-user-data.injectable";
import {
  type ExtensionHostMessage,
  extensionHostChannels,
  maxPartLength,
  splitIntoParts,
} from "../../../common/extension-host/protocol";
import { decodeStructuredClone, encodeStructuredClone } from "../../../common/extension-host/structured-clone-json";
import ipcMainInjectionToken from "../../../common/ipc/ipc-main-injection-token";
import isRootFrameInjectable from "../../../features/population-of-logs-to-a-file/main/is-root-frame.injectable";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import navigateInjectable from "../../start-main-application/lens-window/navigate.injectable";
import controlChannelHandlersInjectable from "../control-channel-handlers.injectable";
import ipcMainInvokeHandlersInjectable, { type IpcMainInvokeHandler } from "../ipc-main-invoke-handlers.injectable";
import extensionHostEnvironmentInjectable from "./environment.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { IpcMain } from "electron";

import type { AppPaths } from "../../../common/app-paths/app-path-injection-token";
import type { ControlChannelHandlers } from "../control-server";
import type { JsonValue } from "../protocol";

const values = (...args: unknown[]) => ({ text: encodeStructuredClone(args) });
const someTypedChannel: MessageChannel<unknown> = { id: "some-typed-channel" };

describe("the channels of the extension host", () => {
  let di: DiContainer;
  let ipcMain: EventEmitter;
  let invokeHandlers: Map<string, IpcMainInvokeHandler>;
  let handlers: ControlChannelHandlers;
  let messages: ExtensionHostMessage[];
  let stop: () => void;

  const request = async (channel: string, payload: JsonValue): Promise<any> => handlers.request(channel, payload);
  const open = (frame: string) => request(extensionHostChannels.open, { frame });
  const post = (frame: string, ...posts: JsonValue[]) => request(extensionHostChannels.post, { frame, posts });
  const invoke = (channel: string, args: JsonValue, frame = "root") =>
    request(extensionHostChannels.invoke, { frame, channel, args });
  const received = () =>
    messages.map(({ frame, channel, args }) => ({
      frame,
      channel,
      args: "text" in args ? decodeStructuredClone(args.text) : args,
    }));

  beforeEach(async () => {
    di = getDiForUnitTesting();
    ipcMain = new EventEmitter();
    di.override(ipcMainInjectionToken, () => ipcMain as unknown as IpcMain);
    di.override(isHeadlessSidecarInjectable, () => true);
    di.override(directoryForUserDataInjectable, () => "/some-directory-for-user-data");
    di.override(appPathsStateInjectable, () => ({
      get: () => new Proxy({}, { get: (_target, name) => `/some-path/${String(name)}` }) as AppPaths,
      set: () => {},
    }));
    di.override(extensionHostEnvironmentInjectable, () => ({
      platform: "darwin",
      arch: "arm64",
      resourcesPath: "/resources",
      cwd: "/",
      env: { SHELL: "/bin/zsh" },
    }));

    invokeHandlers = di.inject(ipcMainInvokeHandlersInjectable);
    handlers = di.inject(controlChannelHandlersInjectable);
    messages = [];
    stop = handlers.subscribe(extensionHostChannels.messages, (message) =>
      messages.push(message as ExtensionHostMessage),
    );
    await open("root");
  });

  it("answers the environment when a frame opens", async () => {
    expect(await open("some-cluster")).toMatchObject({ platform: "darwin", env: { SHELL: "/bin/zsh" } });
  });

  describe("invoke", () => {
    it("rejects holes in the argument list before calling the handler", async () => {
      const handler = vi.fn();

      invokeHandlers.set("some-channel", handler);

      expect(await invoke("some-channel", { text: '["a",2,0,1,"extra",2]' })).toEqual({
        error: "Error: The argument list has holes",
      });
      expect(handler).not.toHaveBeenCalled();
    });

    it("calls the handler with the values and answers its value", async () => {
      const handler = vi.fn((_event: unknown, map: Map<string, Date>) => new Set([map.get("a")]));

      invokeHandlers.set("some-channel", handler);

      const { value } = await invoke("some-channel", values(new Map([["a", new Date(5)]])));

      expect(decodeStructuredClone(value.text)).toEqual(new Set([new Date(5)]));
    });

    it("answers the text of an error, and of a missing handler", async () => {
      invokeHandlers.set("some-channel", () => {
        throw new TypeError("wrong");
      });

      expect(await invoke("some-channel", values())).toEqual({ error: "TypeError: wrong" });
      expect(await invoke("other", values())).toEqual({ error: "Error: No handler registered for 'other'" });
    });

    it("gives the handler an event whose sender sends to the root frame, from a cluster frame too", async () => {
      await open("some-cluster");
      invokeHandlers.set("some-channel", (event) => {
        event.sender.send("some-reply", 1, undefined);
      });

      await invoke("some-channel", values(), "some-cluster");

      expect(received()).toEqual([{ frame: "root", channel: "some-reply", args: [1, undefined] }]);
    });

    it("gives each frame an id of its own, and the root frame its log file", async () => {
      const ids: { processId: number; frameId: number }[] = [];

      invokeHandlers.set("some-channel", ({ processId, frameId }) => void ids.push({ processId, frameId }));
      await open("some-cluster");
      await open("other-cluster");

      for (const frame of ["root", "some-cluster", "other-cluster"]) {
        await invoke("some-channel", values(), frame);
      }

      expect(ids.map(({ frameId }) => frameId)).toEqual([0, 1, 2]);
      expect(ids.map((sender) => isRootFrameInjectable.instantiate(di, undefined)(sender))).toEqual([
        true,
        false,
        false,
      ]);
    });

    it("fails for a frame that is not open", async () => {
      await expect(invoke("some-channel", values(), "some-cluster")).rejects.toThrow("is not open");
    });
  });

  describe("messages of main", () => {
    it("sends a broadcast to the frames that listen, until they stop", async () => {
      await open("some-cluster");
      await post("some-cluster", { seq: 1, kind: "listen", channel: "some-broadcast" });
      ipcMain.listeners("some-broadcast").forEach((listener) => listener({}, "a", 1n));
      await post("some-cluster", { seq: 2, kind: "unlisten", channel: "some-broadcast" });

      expect(received()).toEqual([{ frame: "some-cluster", channel: "some-broadcast", args: ["a", 1n] }]);
      expect(ipcMain.listenerCount("some-broadcast")).toBe(0);
    });

    it("sends a typed message to every frame, and a navigation to none", async () => {
      await open("some-cluster");
      di.inject(sendMessageToChannelInjectionToken)(someTypedChannel, { a: undefined });
      await di.inject(navigateInjectable)("/catalog");

      expect(received()).toEqual([
        { frame: "root", channel: "some-typed-channel", args: [{ a: undefined }] },
        { frame: "some-cluster", channel: "some-typed-channel", args: [{ a: undefined }] },
      ]);
    });

    it("stops the listeners of a frame that closes, opens again, or loses the app", async () => {
      const listen = () => post("root", { seq: 1, kind: "listen", channel: "some-broadcast" });

      await listen();
      await request(extensionHostChannels.close, { frame: "root" });
      expect(ipcMain.listenerCount("some-broadcast")).toBe(0);

      await open("root");
      await listen();
      await open("root");
      expect(ipcMain.listenerCount("some-broadcast")).toBe(0);

      await listen();
      stop();
      expect(ipcMain.listenerCount("some-broadcast")).toBe(0);
      await expect(listen()).rejects.toThrow("is not open");
    });
  });

  describe("posts", () => {
    it("sends to the listeners of main, but not back to the listeners of the app", async () => {
      const listener = vi.fn();

      ipcMain.on("some-channel", listener);
      handlers.subscribe("some-channel", (payload) => messages.push(payload as never));
      await post(
        "root",
        { seq: 1, kind: "listen", channel: "some-channel" },
        { seq: 2, kind: "send", channel: "some-channel", args: values("a", undefined) },
      );

      expect(listener).toHaveBeenCalledExactlyOnceWith(expect.anything(), "a", undefined);
      expect(messages).toEqual([]);
    });

    it("skips a post that it had already, and goes on after one that fails", async () => {
      const listener = vi.fn(() => {
        throw new Error("wrong");
      });
      const send = (seq: number) => ({ seq, kind: "send", channel: "some-channel", args: values(seq) });

      ipcMain.on("some-channel", listener);
      await post("root", send(1), send(2));
      await post("root", send(2), send(3));

      expect(listener.mock.calls.map((call: unknown[]) => call[1])).toEqual([1, 2, 3]);
    });
  });

  describe("synchronous requests", () => {
    const sync = (before: JsonValue[] = []) =>
      request(extensionHostChannels.sync, { frame: "root", before, channel: "some-sync", args: values("a") });

    it("answers the return value, after the posts that the frame sent before", async () => {
      const order: string[] = [];

      ipcMain.on("some-channel", () => order.push("send"));
      ipcMain.on("some-sync", (event, name) => {
        order.push(name);
        event.returnValue = { name };
      });

      const { value } = await sync([{ seq: 1, kind: "send", channel: "some-channel", args: values() }]);

      expect(decodeStructuredClone(value.text)).toEqual({ name: "a" });
      expect(order).toEqual(["send", "a"]);
    });

    it("answers an error when nothing listens", async () => {
      expect(await sync()).toEqual({ error: "Error: No listener registered for 'some-sync'" });
    });
  });

  describe("values longer than a part", () => {
    const long = "x".repeat(maxPartLength + 1);

    it("takes the arguments in parts and answers in parts", async () => {
      invokeHandlers.set("echo", (_event, value) => value);

      const sent = splitIntoParts(encodeStructuredClone([long]));

      for (const [index, data] of sent.entries()) {
        await request(extensionHostChannels.part, { frame: "root", parts: "some-id", index, data });
      }

      const { value } = await invoke("echo", { parts: "some-id", count: sent.length });
      let text = "";

      for (let index = 0; index < value.count; index += 1) {
        text += await request(extensionHostChannels.takePart, { frame: "root", parts: value.parts, index });
      }

      expect(value.count).toBe(2);
      expect(decodeStructuredClone(text)).toBe(long);
      await expect(
        request(extensionHostChannels.takePart, { frame: "root", parts: value.parts, index: 0 }),
      ).rejects.toThrow("no such part");
    });

    it("answers an error when a part is missing", async () => {
      invokeHandlers.set("echo", (_event, value) => value);
      await request(extensionHostChannels.part, { frame: "root", parts: "some-id", index: 1, data: "" });

      expect(await invoke("echo", { parts: "some-id", count: 2 })).toEqual({
        error: "Error: A part of a value is missing",
      });
    });

    it("does not split a surrogate pair", () => {
      expect(splitIntoParts("a\u{1f600}b", 2)).toEqual(["a", "\u{1f600}", "b"]);
      expect(splitIntoParts("\u{1f600}", 1)).toHaveLength(2);
    });
  });

  it.each([
    [extensionHostChannels.open, null],
    [extensionHostChannels.open, {}],
    [extensionHostChannels.post, { frame: "root", posts: [{ seq: 1, kind: "other", channel: "a" }] }],
    [extensionHostChannels.invoke, { frame: "root", channel: "a" }],
    [extensionHostChannels.readFile, { url: "freelens-app://renderer.freelens.app/", offset: -1 }],
  ])("refuses a wrong payload of %s: %j", async (channel, payload) => {
    await expect(request(channel, payload as JsonValue)).rejects.toThrow(TypeError);
  });
});
