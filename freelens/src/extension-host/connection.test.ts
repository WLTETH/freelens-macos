/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { type Connection, connect } from "./connection";

describe("the connection to the native app", () => {
  let received: any[];
  let port: { page: MessagePort; app: MessagePort };

  const answer = (message: object) => port.app.postMessage(JSON.stringify(message));
  const nextMessage = (type: string) =>
    vi.waitFor(() => {
      const message = received.find((message) => message.type === type);

      expect(message).toBeDefined();

      return message;
    });
  const start = async (): Promise<Connection> => {
    const connection = connect(port.page);

    await nextMessage("hello");
    answer({ type: "start", version: 1, requestHeader: { name: "x-some-header", value: "some-value" } });

    return connection;
  };

  beforeEach(() => {
    const channel = new MessageChannel();

    received = [];
    port = { page: channel.port1, app: channel.port2 };
    port.app.onmessage = ({ data }) => received.push(JSON.parse(data));
  });

  afterEach(() => {
    port.app.close();
    vi.unstubAllGlobals();
  });

  it("refuses an app of another version", async () => {
    const connection = connect(port.page);

    answer({ type: "start", version: 2, requestHeader: { name: "", value: "" } });

    await expect(connection).rejects.toThrow("The native app has version 2, not 1");
  });

  it("gives each request its answer", async () => {
    const connection = await start();
    const answers = Promise.allSettled([
      connection.request("some-channel", { a: 1 }),
      connection.request("some-channel", { a: 2 }),
    ]);

    await vi.waitFor(() => expect(received).toHaveLength(3));
    answer({ type: "response", id: received[2].id, ok: false, error: { code: "handler-failed", message: "wrong" } });
    answer({ type: "response", id: received[1].id, ok: true, payload: "answer" });

    expect(await answers).toEqual([
      { status: "fulfilled", value: "answer" },
      { status: "rejected", reason: new Error("wrong") },
    ]);
  });

  it("keeps the messages of the app until somebody listens", async () => {
    const connection = await start();
    const listener = vi.fn();

    answer({ type: "route", action: "push", url: "/a", state: null });
    await new Promise((resolve) => setTimeout(resolve, 10));
    connection.listen(listener);
    answer({ type: "pointer-down" });

    await vi.waitFor(() =>
      expect(listener.mock.calls.map(([message]) => message.type)).toEqual(["route", "pointer-down"]),
    );
  });

  it("sends a synchronous request with the header of the frame", async () => {
    const connection = await start();
    const request = {
      open: vi.fn(),
      setRequestHeader: vi.fn(),
      send: vi.fn(),
      status: 200,
      responseText: JSON.stringify({ ok: true, payload: 5 }),
    };

    vi.stubGlobal("XMLHttpRequest", function XMLHttpRequest() {
      return request;
    });

    expect(connection.requestSync("some-channel", { a: 1 })).toBe(5);
    expect(request.open).toHaveBeenCalledWith("POST", "/host/sync", false);
    expect(request.setRequestHeader).toHaveBeenCalledWith("x-some-header", "some-value");
    expect(JSON.parse(request.send.mock.lastCall?.[0])).toEqual({ channel: "some-channel", payload: { a: 1 } });

    request.status = 403;
    expect(() => connection.requestSync("some-channel", {})).toThrow("403");
  });
});
