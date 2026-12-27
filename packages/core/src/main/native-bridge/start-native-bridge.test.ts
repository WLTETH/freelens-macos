/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { EventEmitter } from "node:events";
import {
  getRequestChannelListenerInjectable,
  type MessageChannel,
  type RequestChannel,
  sendMessageToChannelInjectionToken,
} from "@freelensapp/messaging";
import { runInAction } from "mobx";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import WebSocket from "ws";
import appPathsStateInjectable from "../../common/app-paths/app-paths-state.injectable";
import directoryForUserDataInjectable from "../../common/app-paths/directory-for-user-data/directory-for-user-data.injectable";
import freelensProxyCertificateInjectable from "../../common/certificate/freelens-proxy-certificate.injectable";
import ipcMainInjectionToken from "../../common/ipc/ipc-main-injection-token";
import { buildVersionStateInjectable } from "../../features/vars/build-version/main/init.injectable";
import freelensProxyPortInjectable from "../freelens-proxy/freelens-proxy-port.injectable";
import freelensProxyTokenInjectable from "../freelens-proxy/freelens-proxy-token.injectable";
import { getDiForUnitTesting } from "../getDiForUnitTesting";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import commandLineArgumentsInjectable from "../utils/command-line-arguments.injectable";
import { testCertificate, testCertificateSha256 } from "./__tests__/test-certificate";
import nativeBridgeServerInjectable from "./native-bridge-server.injectable";
import { decodeFrame, decodePipeHandshake, type Frame, type PipeHandshake } from "./protocol";
import startNativeBridgeInjectable from "./start-native-bridge.injectable";
import stopNativeBridgeInjectable from "./stop-native-bridge.injectable";
import writePipeHandshakeInjectable from "./write-pipe-handshake.injectable";

import type { DiContainer } from "@ogre-tools/injectable";
import type { IpcMain } from "electron";

import type { AppPaths } from "../../common/app-paths/app-path-injection-token";

const greetingChannel: RequestChannel<string, string> = { id: "some-greeting-channel" };
const statusChannel: MessageChannel<{ status: string }> = { id: "some-status-channel" };

function open(url: string, token: string) {
  const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${token}` } });
  const frames: Frame[] = [];
  const waiting: Array<(frame: Frame) => void> = [];

  socket.on("message", (data) => {
    const frame = decodeFrame(data.toString());
    const resolve = waiting.shift();

    resolve ? resolve(frame) : frames.push(frame);
  });

  return {
    socket,
    opened: new Promise<void>((resolve, reject) => {
      socket.once("open", () => resolve());
      socket.once("error", reject);
    }),
    closed: new Promise<number>((resolve) => socket.on("close", (code) => resolve(code))),
    send: (frame: object) => socket.send(JSON.stringify(frame)),
    next: () => {
      const frame = frames.shift();

      return frame ? Promise.resolve(frame) : new Promise<Frame>((resolve) => waiting.push(resolve));
    },
  };
}

describe("starting the native bridge", () => {
  let di: DiContainer;
  let handshakes: PipeHandshake[];
  let error: ReturnType<typeof vi.fn>;

  beforeEach(() => {
    di = getDiForUnitTesting();
    handshakes = [];
    error = vi.fn();

    di.override(ipcMainInjectionToken, () => new EventEmitter() as unknown as IpcMain);
    di.override(directoryForUserDataInjectable, () => "/some-directory-for-user-data");
    di.override(appPathsStateInjectable, () => ({
      get: () => new Proxy({}, { get: (_target, name) => `/some-path/${String(name)}` }) as AppPaths,
      set: () => {},
    }));
    di.override(buildVersionStateInjectable, () => "2.0.0");
    di.override(freelensProxyCertificateInjectable, () => ({
      get: () => ({ cert: testCertificate, public: "", private: "" }),
      set: () => {},
    }));
    di.override(writePipeHandshakeInjectable, () => (handshake) => {
      handshakes.push(handshake);
    });
    di.override(commandLineArgumentsInjectable, () => ["/path/to/Freelens", "--handshake-fd=3"]);
    di.inject(freelensProxyPortInjectable).set(49153);

    runInAction(() => {
      di.register(
        getRequestChannelListenerInjectable({
          id: "test",
          channel: greetingChannel,
          getHandler: () => (name) => `hello ${name}`,
        }),
      );
    });
  });

  afterEach(async () => {
    await di.inject(stopNativeBridgeInjectable).run();
  });

  it("does nothing in the Electron app", async () => {
    di.override(isHeadlessSidecarInjectable, () => false);

    await di.inject(startNativeBridgeInjectable).run();

    expect(handshakes).toEqual([]);
    expect(di.inject(nativeBridgeServerInjectable).server).toBeUndefined();
  });

  describe("in the headless sidecar", () => {
    let handshake: PipeHandshake;

    beforeEach(async () => {
      di.override(isHeadlessSidecarInjectable, () => true);
      await di.inject(startNativeBridgeInjectable).run();
      handshake = handshakes[0];
    });

    it("writes one handshake that the contract accepts", () => {
      expect(handshakes).toHaveLength(1);
      expect(decodePipeHandshake(JSON.stringify(handshake))).toEqual(handshake);
    });

    it("hands over the port, token and certificate digest of freelens-proxy", () => {
      expect(handshake.proxy).toEqual({
        port: 49153,
        token: di.inject(freelensProxyTokenInjectable).value,
        certificateSha256: testCertificateSha256,
      });
    });

    it("hands over a control channel on 127.0.0.1 with a token of 32 random bytes", () => {
      expect(handshake.control.host).toBe("127.0.0.1");
      expect(handshake.control.port).toBe(di.inject(nativeBridgeServerInjectable).server?.port);
      expect(Buffer.from(handshake.control.token, "base64url")).toHaveLength(32);
    });

    it("answers a request channel and forwards a message to a subscription over the channel", async () => {
      const client = open(`ws://${handshake.control.host}:${handshake.control.port}/`, handshake.control.token);

      await client.opened;
      client.send({ v: 1, type: "hello", clientName: "test", clientVersion: "1", protocolVersion: 1 });
      expect(await client.next()).toEqual(expect.objectContaining({ type: "ready", sidecarVersion: "2.0.0" }));

      client.send({ v: 1, type: "request", id: "r-1", channel: "some-greeting-channel", payload: "app" });
      expect(await client.next()).toEqual({ v: 1, type: "response", id: "r-1", ok: true, payload: "hello app" });

      client.send({ v: 1, type: "subscribe", id: "s-1", channel: "some-status-channel" });
      expect(await client.next()).toEqual({ v: 1, type: "subscribed", id: "s-1" });
      di.inject(sendMessageToChannelInjectionToken)(statusChannel, { status: "connected" });
      expect(await client.next()).toEqual({
        v: 1,
        type: "event",
        id: "s-1",
        channel: "some-status-channel",
        payload: { status: "connected" },
      });

      await di.inject(stopNativeBridgeInjectable).run();

      expect(await client.closed).toBe(4500);
    });

    it("refuses a connection with the proxy token instead of the control token", async () => {
      const client = open(
        `ws://${handshake.control.host}:${handshake.control.port}/`,
        di.inject(freelensProxyTokenInjectable).value,
      );

      await expect(client.opened).rejects.toThrow("401");
    });
  });

  it.each([[[]], [["--handshake-fd=4"]], [["--handshake-fd"]]])(
    "writes no handshake, and keeps the control channel, without --handshake-fd=3 in %j",
    async (args) => {
      const warn = vi.fn();
      const { loggerInjectionToken } = await import("@freelensapp/logger");

      di.override(isHeadlessSidecarInjectable, () => true);
      di.override(commandLineArgumentsInjectable, () => ["/path/to/Freelens", ...args]);
      di.override(loggerInjectionToken, () => ({ info: vi.fn(), warn, error, debug: vi.fn() }) as never);

      await di.inject(startNativeBridgeInjectable).run();

      expect(handshakes).toEqual([]);
      expect(warn.mock.calls).toEqual([
        ["[NATIVE-BRIDGE]: started without --handshake-fd=3, so no handshake is written"],
      ]);
      expect(di.inject(nativeBridgeServerInjectable).server).toBeDefined();
    },
  );

  it("keeps running and logs no token when the handshake cannot be written", async () => {
    di.override(isHeadlessSidecarInjectable, () => true);
    di.override(writePipeHandshakeInjectable, () => () => {
      throw new Error("File descriptor 3 is not a pipe");
    });

    const { loggerInjectionToken } = await import("@freelensapp/logger");

    di.override(loggerInjectionToken, () => ({ info: vi.fn(), warn: vi.fn(), error, debug: vi.fn() }) as never);

    await di.inject(startNativeBridgeInjectable).run();

    expect(error.mock.calls).toEqual([
      ["[NATIVE-BRIDGE]: cannot write the handshake: File descriptor 3 is not a pipe"],
    ]);
    expect(di.inject(nativeBridgeServerInjectable).server).toBeDefined();
  });
});
