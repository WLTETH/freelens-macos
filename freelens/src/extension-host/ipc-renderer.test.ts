/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import {
  decodeStructuredClone,
  type ExtensionHostMessage,
  type ExtensionHostValue,
  encodeStructuredClone,
  extensionHostChannels,
  maxPartLength,
} from "@freelensapp/core/extension-host/protocol";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { IpcRenderer } from "./ipc-renderer";

import type { Connection } from "./connection";

const encoded = (value: unknown): ExtensionHostValue => ({ text: encodeStructuredClone(value) });
const longText = "x".repeat(maxPartLength + 10);

describe("the ipcRenderer of the extension host", () => {
  let requests: { channel: string; payload: any }[];
  let syncRequests: { channel: string; payload: any }[];
  let answers: Record<string, (payload: any) => unknown>;
  let emit: (message: ExtensionHostMessage) => void;
  let ipcRenderer: IpcRenderer;

  const posts = () => requests.filter(({ channel }) => channel === extensionHostChannels.post);
  const message = (channel: string, ...args: unknown[]) => emit({ frame: "root", channel, args: encoded(args) });

  beforeEach(() => {
    vi.stubGlobal("reportError", vi.fn());
    requests = [];
    syncRequests = [];
    answers = {};

    const connection: Connection = {
      requestHeader: { name: "x", value: "y" },
      send: () => {},
      listen: () => () => {},
      request: async (channel, payload) => {
        requests.push({ channel, payload });

        return answers[channel]?.(payload) ?? null;
      },
      requestSync: (channel, payload) => {
        syncRequests.push({ channel, payload });

        return answers[channel]?.(payload) ?? null;
      },
      onEvent: (listener) => {
        emit = listener;
      },
    };

    ipcRenderer = new IpcRenderer(connection, "root");
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("listens in main from the first listener of a channel to the last", async () => {
    const listener = vi.fn();
    const other = vi.fn();

    ipcRenderer.on("some-channel", listener);
    ipcRenderer.once("some-channel", other);
    message("some-channel", 1, undefined);
    message("some-channel", new Map([["a", 1]]));
    await vi.waitFor(() => expect(listener).toHaveBeenCalledTimes(2));
    ipcRenderer.off("some-channel", listener);

    expect(listener.mock.calls[0].slice(1)).toEqual([1, undefined]);
    expect(listener.mock.calls[1].slice(1)).toEqual([new Map([["a", 1]])]);
    expect(other).toHaveBeenCalledOnce();
    expect(posts().flatMap(({ payload }) => payload.posts)).toEqual([
      { seq: 1, kind: "listen", channel: "some-channel" },
      { seq: 2, kind: "unlisten", channel: "some-channel" },
    ]);
  });

  it("goes on after a listener that throws", async () => {
    const listener = vi.fn(() => {
      throw new Error("wrong");
    });

    ipcRenderer.on("some-channel", listener);
    message("some-channel");
    message("some-channel");

    await vi.waitFor(() => expect(listener).toHaveBeenCalledTimes(2));
    expect(reportError).toHaveBeenCalledTimes(2);
  });

  it("invokes a handler, also when the method is taken off the object", async () => {
    answers[extensionHostChannels.invoke] = ({ args }) => ({
      value: encoded(new Set(decodeStructuredClone(args.text) as unknown[])),
    });

    const { invoke } = ipcRenderer;

    expect(await invoke("some-channel", new Date(5), undefined)).toEqual(new Set([new Date(5), undefined]));
  });

  it("rejects as Electron does when the handler fails", async () => {
    answers[extensionHostChannels.invoke] = () => ({ error: "TypeError: wrong" });

    await expect(ipcRenderer.invoke("some-channel")).rejects.toThrow(
      "Error invoking remote method 'some-channel': TypeError: wrong",
    );
  });

  it("splits a long value, and takes a long answer in parts", async () => {
    answers[extensionHostChannels.invoke] = () => ({ value: { parts: "some-id", count: 2 } });
    answers[extensionHostChannels.takePart] = ({ index }) => ['["a",0', "]"][index];

    expect(await ipcRenderer.invoke("some-channel", longText)).toEqual([]);

    const parts = requests
      .filter(({ channel }) => channel === extensionHostChannels.part)
      .map(({ payload }) => payload);
    const { args } = requests.find(({ channel }) => channel === extensionHostChannels.invoke)!.payload;

    expect(args).toEqual({ parts: parts[0].parts, count: 2 });
    expect(decodeStructuredClone(parts.map(({ data }) => data).join(""))).toEqual([longText]);
  });

  it("delivers messages in order, and before the answer that main sent after them", async () => {
    const seen: unknown[] = [];
    let givePart = (_part: string) => {};

    answers[extensionHostChannels.takePart] = () => new Promise((resolve) => (givePart = resolve));
    answers[extensionHostChannels.invoke] = () => {
      emit({ frame: "root", channel: "some-channel", args: { parts: "some-id", count: 1 } });
      message("some-channel", "second");

      return { value: encoded("answer") };
    };
    ipcRenderer.on("some-channel", (_event, value) => seen.push(value));

    const answer = ipcRenderer.invoke("other").then((value) => seen.push(value));

    await new Promise((resolve) => setTimeout(resolve));
    expect(seen).toEqual([]);
    givePart(encodeStructuredClone(["first"]));
    await answer;

    expect(seen).toEqual(["first", "second", "answer"]);
  });

  it("brings the posts that main may not have yet with a synchronous request", async () => {
    answers[extensionHostChannels.sync] = () => ({ value: encoded("answer") });
    ipcRenderer.send("some-channel", 1);

    expect(ipcRenderer.sendSync("some-sync-channel", 2)).toBe("answer");
    expect(syncRequests).toEqual([
      {
        channel: extensionHostChannels.sync,
        payload: {
          frame: "root",
          before: [{ seq: 1, kind: "send", channel: "some-channel", args: encoded([1]) }],
          channel: "some-sync-channel",
          args: encoded([2]),
        },
      },
    ]);

    await new Promise((resolve) => setTimeout(resolve));
    ipcRenderer.sendSync("some-sync-channel");
    expect(syncRequests[1].payload.before).toEqual([]);
  });

  it("brings the parts of such a post too", () => {
    answers[extensionHostChannels.sync] = () => ({ value: encoded(undefined) });
    ipcRenderer.send("some-channel", longText);
    ipcRenderer.sendSync("some-sync-channel");

    expect(syncRequests.map(({ channel }) => channel)).toEqual([
      extensionHostChannels.part,
      extensionHostChannels.part,
      extensionHostChannels.sync,
    ]);
  });
});
