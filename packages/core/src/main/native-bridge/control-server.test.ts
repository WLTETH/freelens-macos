/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import WebSocket from "ws";
import {
  authorizeUpgrade,
  ChannelNotFoundError,
  type ControlChannelHandlers,
  type ControlServer,
  isLoopbackAddress,
  startControlServer,
} from "./control-server";
import { decodeFrame, type Frame, maxFrameBytes } from "./protocol";

const fixtureDirectory = join(__dirname, "../../../../../macos/contract/fixtures");
const fixture = (name: string) => readFileSync(join(fixtureDirectory, name), "utf8");
const fixtureJson = (name: string) => JSON.parse(fixture(name));

const token = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ";

interface Client {
  socket: WebSocket;
  next(): Promise<Frame>;
  send(text: string | object): void;
  closed: Promise<number>;
}

function connect(port: number, headers: Record<string, string> = { Authorization: `Bearer ${token}` }) {
  const socket = new WebSocket(`ws://127.0.0.1:${port}/`, { headers });
  const frames: Frame[] = [];
  const waiting: Array<(frame: Frame) => void> = [];

  socket.on("message", (data) => {
    const frame = decodeFrame(data.toString());
    const resolve = waiting.shift();

    if (resolve) {
      resolve(frame);
    } else {
      frames.push(frame);
    }
  });

  const closed = new Promise<number>((resolve) => socket.on("close", (code) => resolve(code)));

  const client: Client = {
    socket,
    next: () => {
      const frame = frames.shift();

      return frame ? Promise.resolve(frame) : new Promise((resolve) => waiting.push(resolve));
    },
    send: (text) => socket.send(typeof text === "string" ? text : JSON.stringify(text)),
    closed,
  };

  return client;
}

const opened = (client: Client) =>
  new Promise<void>((resolve, reject) => {
    client.socket.once("open", () => resolve());
    client.socket.once("error", reject);
  });

const refusedWith = (client: Client) =>
  new Promise<number>((resolve) => {
    client.socket.once("unexpected-response", (_request, response) => resolve(response.statusCode ?? 0));
    client.socket.once("error", () => {});
  });

describe("the control channel server", () => {
  let server: ControlServer;
  let handlers: ControlChannelHandlers;
  let clients: Client[];

  const readyClient = async () => {
    const client = connect(server.port);

    clients.push(client);
    await opened(client);
    client.send(fixture("hello.json"));
    expect((await client.next()).type).toBe("ready");

    return client;
  };

  beforeEach(async () => {
    clients = [];
    handlers = {
      request: vi.fn(),
      message: vi.fn(),
      subscribe: vi.fn(() => () => {}),
    };
    server = await startControlServer({
      token,
      sidecarVersion: "2.0.0",
      handlers: {
        request: (...args) => handlers.request(...args),
        message: (...args) => handlers.message(...args),
        subscribe: (...args) => handlers.subscribe(...args),
      },
      logger: { info: vi.fn(), warn: vi.fn(), error: vi.fn() },
    });
  });

  afterEach(async () => {
    clients.forEach((client) => client.socket.terminate());
    await server.close();
  });

  describe("authentication", () => {
    it("refuses a connection without a token with HTTP 401", async () => {
      const client = connect(server.port, {});

      expect(await refusedWith(client)).toBe(401);
    });

    it("refuses a connection with a wrong token with HTTP 401", async () => {
      const client = connect(server.port, { Authorization: `Bearer ${token.slice(1)}x` });

      expect(await refusedWith(client)).toBe(401);
    });

    it("refuses a token that is not a bearer token", async () => {
      const client = connect(server.port, { Authorization: `Basic ${token}` });

      expect(await refusedWith(client)).toBe(401);
    });

    it("answers a plain HTTP request without upgrading", async () => {
      const response = await fetch(`http://127.0.0.1:${server.port}/`);

      expect(response.status).toBe(426);
    });
  });

  describe("loopback", () => {
    it.each(["127.0.0.1", "127.1.2.3", "::1", "::ffff:127.0.0.1"])("takes %s as loopback", (address) => {
      expect(isLoopbackAddress(address)).toBe(true);
    });

    it.each(["10.0.0.5", "192.168.1.2", "::ffff:10.0.0.5", "fe80::1", "0.0.0.0", "", undefined])(
      "does not take %s as loopback",
      (address) => {
        expect(isLoopbackAddress(address)).toBe(false);
      },
    );

    it("refuses a connection from an address that is not loopback with HTTP 403, even with the token", () => {
      const request = { headers: { authorization: `Bearer ${token}` }, socket: { remoteAddress: "10.0.0.5" } };

      expect(authorizeUpgrade(request, token)).toBe(403);
    });

    it("accepts a loopback connection with the token", () => {
      const request = { headers: { authorization: `Bearer ${token}` }, socket: { remoteAddress: "127.0.0.1" } };

      expect(authorizeUpgrade(request, token)).toBe(101);
    });

    it("listens on 127.0.0.1 only", async () => {
      await expect(fetch(`http://[::1]:${server.port}/`)).rejects.toThrow();
    });
  });

  describe("handshake", () => {
    it("answers the hello fixture with a ready frame of the fixture's shape", async () => {
      const client = connect(server.port);

      clients.push(client);
      await opened(client);
      client.send(fixture("hello.json"));

      expect(await client.next()).toEqual({ ...fixtureJson("ready.json"), sidecarVersion: "2.0.0" });
    });

    it("closes with 4400 for a frame other than hello before ready", async () => {
      const client = connect(server.port);

      clients.push(client);
      await opened(client);
      client.send(fixture("ping.json"));

      expect(await client.closed).toBe(4400);
    });

    it("closes with 4400 for an invalid first frame", async () => {
      const client = connect(server.port);

      clients.push(client);
      await opened(client);
      client.send("{");

      expect(await client.closed).toBe(4400);
    });

    it("closes with 4401 for a hello with a protocol version it does not know", async () => {
      const client = connect(server.port);

      clients.push(client);
      await opened(client);
      client.send({ ...fixtureJson("hello.json"), protocolVersion: 2 });

      expect(await client.closed).toBe(4401);
    });

    it("closes with 4401 for a first frame of another frame version", async () => {
      const client = connect(server.port);

      clients.push(client);
      await opened(client);
      client.send({ ...fixtureJson("hello.json"), v: 2 });

      expect(await client.closed).toBe(4401);
    });

    it("closes the first client with 4409 when a second one connects", async () => {
      const first = await readyClient();
      const second = await readyClient();

      expect(await first.closed).toBe(4409);
      second.send(fixture("ping.json"));
      expect(await second.next()).toEqual(fixtureJson("pong.json"));
    });

    it("closes the client with 4500 when the sidecar stops", async () => {
      const client = await readyClient();

      await server.close();

      expect(await client.closed).toBe(4500);
    });
  });

  describe("fixture round-trip", () => {
    it("answers the ping fixture with the pong fixture", async () => {
      const client = await readyClient();

      client.send(fixture("ping.json"));

      expect(await client.next()).toEqual(fixtureJson("pong.json"));
    });

    it("forwards the request fixture and answers with the response-ok fixture", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockResolvedValue(undefined);
      client.send(fixture("request.json"));

      expect(await client.next()).toEqual(fixtureJson("response-ok.json"));
      expect(handlers.request).toHaveBeenCalledWith(
        "remove-cluster-context-from-kubeconfig",
        fixtureJson("request.json").payload,
      );
    });

    it("answers a request for a channel without a handler with the response-error fixture", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockImplementation((channel) => {
        throw new ChannelNotFoundError(channel);
      });
      client.send({ v: 1, type: "request", id: "r-2", channel: "unknown", payload: null });

      expect(await client.next()).toEqual(fixtureJson("response-error.json"));
    });

    it("forwards the message fixture without an answer", async () => {
      const client = await readyClient();

      client.send(fixture("message.json"));
      client.send(fixture("ping.json"));

      expect(await client.next()).toEqual(fixtureJson("pong.json"));
      expect(handlers.message).toHaveBeenCalledWith("clear-as-deleting", "cluster-id-1");
    });

    it("answers the subscribe fixture with the subscribed fixture, then sends the event fixture", async () => {
      const client = await readyClient();
      let emit: (payload: unknown) => void = () => {};

      vi.mocked(handlers.subscribe).mockImplementation((_channel, emitter) => {
        emit = emitter;

        return () => {};
      });
      client.send(fixture("subscribe.json"));

      expect(await client.next()).toEqual(fixtureJson("subscribed.json"));
      emit(fixtureJson("event.json").payload);
      expect(await client.next()).toEqual(fixtureJson("event.json"));
    });

    it("answers a subscription to a channel without a handler with the error-subscribe fixture", async () => {
      const client = await readyClient();

      vi.mocked(handlers.subscribe).mockImplementation((channel) => {
        throw new ChannelNotFoundError(channel);
      });
      client.send({ v: 1, type: "subscribe", id: "s-2", channel: "nope" });

      expect(await client.next()).toEqual(fixtureJson("error-subscribe.json"));
    });

    it("answers a frame that is not JSON after ready with the error fixture and stays open", async () => {
      const client = await readyClient();

      client.send("{");

      expect(await client.next()).toEqual(fixtureJson("error.json"));
      client.send(fixture("ping.json"));
      expect(await client.next()).toEqual(fixtureJson("pong.json"));
    });
  });

  describe("channel forwarding", () => {
    it("answers requests in the order they finish", async () => {
      const client = await readyClient();
      let finishSlow: (value: unknown) => void = () => {};

      vi.mocked(handlers.request).mockImplementation((channel) =>
        channel === "slow" ? new Promise((resolve) => (finishSlow = resolve)) : "fast-result",
      );
      client.send({ v: 1, type: "request", id: "a", channel: "slow", payload: null });
      client.send({ v: 1, type: "request", id: "b", channel: "fast", payload: null });

      expect(await client.next()).toEqual({ v: 1, type: "response", id: "b", ok: true, payload: "fast-result" });
      finishSlow({ done: true });
      expect(await client.next()).toEqual({ v: 1, type: "response", id: "a", ok: true, payload: { done: true } });
    });

    it("answers a handler that throws with handler-failed and its message", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockRejectedValue(new Error("some failure"));
      client.send({ v: 1, type: "request", id: "r", channel: "c", payload: 1 });

      expect(await client.next()).toEqual({
        v: 1,
        type: "response",
        id: "r",
        ok: false,
        error: { code: "handler-failed", message: "some failure" },
      });
    });

    it("answers a result that is not JSON with handler-failed", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockResolvedValue(10n);
      client.send({ v: 1, type: "request", id: "r", channel: "c", payload: 1 });

      expect(await client.next()).toEqual(
        expect.objectContaining({ id: "r", ok: false, error: expect.objectContaining({ code: "handler-failed" }) }),
      );
    });

    it("answers a result larger than 16 MiB with handler-failed instead of the frame", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockResolvedValue("x".repeat(maxFrameBytes));
      client.send({ v: 1, type: "request", id: "big", channel: "c", payload: 1 });

      expect(await client.next()).toEqual({
        v: 1,
        type: "response",
        id: "big",
        ok: false,
        error: { code: "handler-failed", message: "The payload is larger than 16 MiB" },
      });
    });

    it("drops an event larger than 16 MiB and keeps the connection", async () => {
      const client = await readyClient();
      let emit: (payload: unknown) => void = () => {};

      vi.mocked(handlers.subscribe).mockImplementation((_channel, emitter) => {
        emit = emitter;

        return () => {};
      });
      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });
      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s" });

      emit("x".repeat(maxFrameBytes));
      emit("small");

      expect(await client.next()).toEqual({ v: 1, type: "event", id: "s", channel: "c", payload: "small" });
    });

    it("answers a request with the id of an open request with duplicate-id", async () => {
      const client = await readyClient();

      vi.mocked(handlers.request).mockReturnValue(new Promise(() => {}));
      client.send({ v: 1, type: "request", id: "same", channel: "c", payload: 1 });
      client.send({ v: 1, type: "request", id: "same", channel: "c", payload: 2 });

      expect(await client.next()).toEqual(
        expect.objectContaining({ id: "same", ok: false, error: expect.objectContaining({ code: "duplicate-id" }) }),
      );
      expect(handlers.request).toHaveBeenCalledTimes(1);
    });

    it("answers a request without a payload with a failed response for its id", async () => {
      const client = await readyClient();

      client.send({ v: 1, type: "request", id: "r", channel: "c" });

      expect(await client.next()).toEqual(
        expect.objectContaining({
          type: "response",
          id: "r",
          ok: false,
          error: expect.objectContaining({ code: "bad-frame" }),
        }),
      );
    });

    it("answers a frame the sidecar sends, such as ready, with unknown-frame", async () => {
      const client = await readyClient();

      client.send(fixture("ready.json"));

      expect(await client.next()).toEqual(
        expect.objectContaining({ type: "error", error: expect.objectContaining({ code: "unknown-frame" }) }),
      );
    });

    it.each([
      ["ready", { v: 1, type: "ready" }],
      ["response", { v: 1, type: "response", id: "r" }],
      ["error", { v: 1, type: "error" }],
      ["event", { v: 1, type: "event", id: "s" }],
    ])("answers an invalid %s frame, which only the sidecar sends, with unknown-frame", async (_type, frame) => {
      const client = await readyClient();

      client.send(frame);

      expect(await client.next()).toEqual(
        expect.objectContaining({ type: "error", error: expect.objectContaining({ code: "unknown-frame" }) }),
      );
    });

    it("answers a message for a channel without a listener with channel-not-found", async () => {
      const client = await readyClient();

      vi.mocked(handlers.message).mockImplementation((channel) => {
        throw new ChannelNotFoundError(channel);
      });
      client.send({ v: 1, type: "message", channel: "nope", payload: null });

      expect(await client.next()).toEqual({
        v: 1,
        type: "error",
        error: { code: "channel-not-found", message: "No handler for channel", details: { channel: "nope" } },
      });
    });

    it("sends the events a subscription emits at once after the subscribed frame", async () => {
      const client = await readyClient();

      vi.mocked(handlers.subscribe).mockImplementation((_channel, emit) => {
        emit("first");

        return () => {};
      });
      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });

      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s" });
      expect(await client.next()).toEqual({ v: 1, type: "event", id: "s", channel: "c", payload: "first" });
    });

    it("answers a subscription with the id of an open one with duplicate-id", async () => {
      const client = await readyClient();

      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });
      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s" });
      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });

      expect(await client.next()).toEqual(
        expect.objectContaining({ type: "error", id: "s", error: expect.objectContaining({ code: "duplicate-id" }) }),
      );
    });

    it("stops a subscription on unsubscribe and sends no more events for it", async () => {
      const client = await readyClient();
      const dispose = vi.fn();
      let emit: (payload: unknown) => void = () => {};

      vi.mocked(handlers.subscribe).mockImplementation((_channel, emitter) => {
        emit = emitter;

        return dispose;
      });
      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });
      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s" });
      client.send({ v: 1, type: "unsubscribe", id: "s" });
      client.send(fixture("ping.json"));
      expect(await client.next()).toEqual(fixtureJson("pong.json"));

      emit("late");
      client.send(fixture("ping.json"));

      expect(await client.next()).toEqual(fixtureJson("pong.json"));
      expect(dispose).toHaveBeenCalledTimes(1);
    });

    it("stops every subscription when the client goes away", async () => {
      const client = await readyClient();
      const dispose = vi.fn();

      vi.mocked(handlers.subscribe).mockReturnValue(dispose);
      client.send({ v: 1, type: "subscribe", id: "s", channel: "c" });
      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s" });

      client.socket.close();
      await client.closed;
      await vi.waitFor(() => expect(dispose).toHaveBeenCalledTimes(1));
    });
  });
});
