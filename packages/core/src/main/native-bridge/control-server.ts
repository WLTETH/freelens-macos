/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { createServer, STATUS_CODES } from "node:http";
import { isIP } from "node:net";
import { WebSocketServer } from "ws";
import { tokenMatches } from "../freelens-proxy/freelens-proxy-token";
import { closeCodes, decodeFrame, encodeFrame, FrameDecodeError, maxFrameBytes, protocolVersion } from "./protocol";
import type { IncomingMessage } from "node:http";
import type { AddressInfo, Socket } from "node:net";

import type { Logger } from "@freelensapp/logger";

import type WebSocket from "ws";

import type { ErrorCode, Frame, JsonValue, ProtocolError } from "./protocol";

/**
 * The host of the control channel. The server binds to it, and to nothing
 * else, so that no other machine can reach it.
 */
export const controlHost = "127.0.0.1";

export const capabilities = ["request", "message", "subscribe"];

/**
 * Thrown by a handler when no request channel, message channel or
 * subscription channel has the name. The client gets `channel-not-found`.
 */
export class ChannelNotFoundError extends Error {
  constructor(readonly channel: string) {
    super(`No handler for channel "${channel}"`);
  }
}

export type Disposer = () => void;

/**
 * What the control channel forwards to. The server takes care of the
 * protocol; the handlers know the channels.
 */
export interface ControlChannelHandlers {
  request(channel: string, payload: JsonValue): Promise<unknown> | unknown;
  message(channel: string, payload: JsonValue): void;
  /**
   * Starts to send the messages of a channel to `emit`, and returns the
   * function that stops it. `emit` may run before `subscribe` returns: the
   * server sends those events after the `subscribed` frame.
   */
  subscribe(channel: string, emit: (payload: unknown) => void): Disposer;
}

export interface ControlServerOptions {
  token: string;
  sidecarVersion: string;
  handlers: ControlChannelHandlers;
  logger: Pick<Logger, "info" | "warn" | "error">;
  /** 0, the default, lets the system pick a free port. */
  port?: number;
}

export interface ControlServer {
  readonly port: number;
  /** Closes the client with 4500 and stops listening. */
  close(): Promise<void>;
}

/**
 * Whether an address is a loopback address: 127.0.0.0/8, `::1`, or
 * 127.0.0.0/8 mapped into IPv6.
 */
export function isLoopbackAddress(address: string | undefined): boolean {
  if (!address) {
    return false;
  }

  const ipv4 = address.startsWith("::ffff:") ? address.slice("::ffff:".length) : address;

  if (isIP(ipv4) === 4) {
    return ipv4.startsWith("127.");
  }

  return address === "::1";
}

const bearerPrefix = "Bearer ";

/**
 * The HTTP status of an upgrade request: 101 to upgrade, 403 for an address
 * that is not loopback, 401 for a missing or wrong token. The token is
 * compared in constant time.
 */
export function authorizeUpgrade(
  request: Pick<IncomingMessage, "headers"> & { socket: Pick<Socket, "remoteAddress"> },
  token: string,
): 101 | 401 | 403 {
  if (!isLoopbackAddress(request.socket.remoteAddress)) {
    return 403;
  }

  const authorization = request.headers.authorization;
  const candidate =
    typeof authorization === "string" && authorization.startsWith(bearerPrefix)
      ? authorization.slice(bearerPrefix.length)
      : undefined;

  return tokenMatches(token, candidate) ? 101 : 401;
}

const protocolError = (code: ErrorCode, message: string, details?: JsonValue): ProtocolError =>
  details === undefined ? { code, message } : { code, message, details };

const errorOf = (error: unknown): ProtocolError => {
  if (error instanceof ChannelNotFoundError) {
    return protocolError("channel-not-found", "No handler for channel", { channel: error.channel });
  }

  return protocolError("handler-failed", error instanceof Error ? error.message : String(error));
};

// The frames that only the sidecar sends. The app gets `unknown-frame` for them.
const sidecarFrameTypes = new Set(["ready", "response", "subscribed", "event", "error"]);

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/**
 * The `type` and `id` of a frame that failed to decode, when it has them, so
 * that the error can answer the request or the subscription.
 */
function idOfUndecodableFrame(text: string): { type?: unknown; id?: string } {
  try {
    const parsed: unknown = JSON.parse(text);

    if (isRecord(parsed)) {
      return { type: parsed.type, id: typeof parsed.id === "string" ? parsed.id : undefined };
    }
  } catch {
    // Not JSON: no id.
  }

  return {};
}

const textOf = (data: WebSocket.RawData) =>
  (Array.isArray(data) ? Buffer.concat(data) : Buffer.isBuffer(data) ? data : Buffer.from(data)).toString("utf8");

// A close reason has at most 123 bytes.
const closeReason = (reason: string) => Buffer.from(reason).subarray(0, 120).toString("utf8");

class ControlConnection {
  private ready = false;
  private readonly pendingRequests = new Set<string>();
  private readonly subscriptions = new Map<string, Disposer>();

  constructor(
    private readonly socket: WebSocket,
    private readonly options: ControlServerOptions,
  ) {
    socket.on("message", (data, isBinary) => this.receive(data, isBinary));
    socket.on("close", () => this.dispose());
    socket.on("error", (error) => options.logger.warn(`[NATIVE-BRIDGE]: control channel error: ${error.message}`));
  }

  close(code: number, reason: string) {
    this.socket.close(code, closeReason(reason));
  }

  private get isOpen() {
    return this.socket.readyState === this.socket.OPEN;
  }

  private send(frame: Frame) {
    if (!this.isOpen) {
      return;
    }

    let text: string;

    try {
      text = encodeFrame(frame);
    } catch (error) {
      // A payload that is not JSON, for example one with a cycle or a bigint.
      this.options.logger.error(`[NATIVE-BRIDGE]: cannot encode a "${frame.type}" frame`, error);

      if (frame.type === "response") {
        this.send({ v: 1, type: "response", id: frame.id, ok: false, error: errorOf(error) });
      }

      return;
    }

    // The app refuses a larger message and drops the connection with it.
    if (Buffer.byteLength(text, "utf8") > maxFrameBytes) {
      this.options.logger.error(`[NATIVE-BRIDGE]: dropped a "${frame.type}" frame larger than ${maxFrameBytes} bytes`);

      if (frame.type === "response") {
        this.send({
          v: 1,
          type: "response",
          id: frame.id,
          ok: false,
          error: protocolError("handler-failed", "The payload is larger than 16 MiB"),
        });
      }

      return;
    }

    this.socket.send(text);
  }

  private sendError(error: ProtocolError, id?: string) {
    this.send(id === undefined ? { v: 1, type: "error", error } : { v: 1, type: "error", id, error });
  }

  private receive(data: WebSocket.RawData, isBinary: boolean) {
    const text = isBinary ? undefined : textOf(data);
    let frame: Frame;

    try {
      if (text === undefined) {
        throw new FrameDecodeError("bad-frame", "Frame must be a text message");
      }

      frame = decodeFrame(text);
    } catch (error) {
      if (!(error instanceof FrameDecodeError)) {
        throw error;
      }

      this.rejectUndecodable(error, text);

      return;
    }

    if (!this.ready) {
      this.receiveFirst(frame);
    } else {
      this.receiveReady(frame);
    }
  }

  private rejectUndecodable(error: FrameDecodeError, text: string | undefined) {
    if (!this.ready) {
      this.close(
        error.code === "unsupported-version" ? closeCodes.unsupportedVersion : closeCodes.badFrame,
        error.message,
      );

      return;
    }

    const { type, id } = text === undefined ? {} : idOfUndecodableFrame(text);

    // A frame that only the sidecar sends is in the wrong direction, whatever
    // else is wrong with it.
    if (typeof type === "string" && sidecarFrameTypes.has(type)) {
      this.sendError(protocolError("unknown-frame", `The app does not send "${type}" frames`));

      return;
    }

    const failure = protocolError(error.code, error.message);

    if (type === "request" && id !== undefined && !this.isInUse(id)) {
      this.send({ v: 1, type: "response", id, ok: false, error: failure });
    } else if (type === "subscribe" && id !== undefined && !this.isInUse(id)) {
      this.sendError(failure, id);
    } else {
      this.sendError(failure);
    }
  }

  private receiveFirst(frame: Frame) {
    if (frame.type !== "hello") {
      this.close(closeCodes.badFrame, "The first frame must be hello");

      return;
    }

    if (frame.protocolVersion !== protocolVersion) {
      this.close(closeCodes.unsupportedVersion, `Protocol version ${frame.protocolVersion} is not supported`);

      return;
    }

    this.ready = true;
    this.send({
      v: 1,
      type: "ready",
      protocolVersion,
      sidecarVersion: this.options.sidecarVersion,
      capabilities,
    });
  }

  private isInUse(id: string) {
    return this.pendingRequests.has(id) || this.subscriptions.has(id);
  }

  private receiveReady(frame: Frame) {
    if (sidecarFrameTypes.has(frame.type)) {
      this.sendError(protocolError("unknown-frame", `The app does not send "${frame.type}" frames`));

      return;
    }

    switch (frame.type) {
      case "hello":
        this.sendError(protocolError("bad-frame", "hello was already sent"));
        break;
      case "request":
        void this.request(frame.id, frame.channel, frame.payload);
        break;
      case "message":
        this.message(frame.channel, frame.payload);
        break;
      case "subscribe":
        this.subscribe(frame.id, frame.channel);
        break;
      case "unsubscribe":
        this.unsubscribe(frame.id);
        break;
      case "ping":
        this.send({ v: 1, type: "pong", nonce: frame.nonce });
        break;
      case "pong":
        break;
    }
  }

  private async request(id: string, channel: string, payload: JsonValue) {
    if (this.isInUse(id)) {
      this.send({ v: 1, type: "response", id, ok: false, error: protocolError("duplicate-id", "The id is in use") });

      return;
    }

    this.pendingRequests.add(id);

    try {
      const result = await this.options.handlers.request(channel, payload);

      if (this.pendingRequests.delete(id)) {
        this.send({ v: 1, type: "response", id, ok: true, payload: (result ?? null) as JsonValue });
      }
    } catch (error) {
      if (this.pendingRequests.delete(id)) {
        this.send({ v: 1, type: "response", id, ok: false, error: errorOf(error) });
      }
    }
  }

  private message(channel: string, payload: JsonValue) {
    try {
      this.options.handlers.message(channel, payload);
    } catch (error) {
      this.sendError(errorOf(error));
    }
  }

  private subscribe(id: string, channel: string) {
    if (this.isInUse(id)) {
      this.sendError(protocolError("duplicate-id", "The id is in use"), id);

      return;
    }

    // Events that the handler emits before the `subscribed` frame wait here.
    let early: unknown[] | undefined = [];
    const emit = (payload: unknown) => {
      if (!this.subscriptions.has(id)) {
        return;
      }

      if (early) {
        early.push(payload);
      } else {
        this.send({ v: 1, type: "event", id, channel, payload: (payload ?? null) as JsonValue });
      }
    };

    // Taken before the handler runs, so that `emit` accepts its first events.
    this.subscriptions.set(id, () => {});

    try {
      this.subscriptions.set(id, this.options.handlers.subscribe(channel, emit));
    } catch (error) {
      this.subscriptions.delete(id);
      this.sendError(errorOf(error), id);

      return;
    }

    const queued = early;

    early = undefined;
    this.send({ v: 1, type: "subscribed", id });
    queued.forEach(emit);
  }

  private unsubscribe(id: string) {
    const dispose = this.subscriptions.get(id);

    this.subscriptions.delete(id);
    dispose?.();
  }

  private dispose() {
    const disposers = [...this.subscriptions.values()];

    this.subscriptions.clear();
    this.pendingRequests.clear();

    for (const dispose of disposers) {
      try {
        dispose();
      } catch (error) {
        this.options.logger.error("[NATIVE-BRIDGE]: failed to stop a subscription", error);
      }
    }
  }
}

const rejectUpgrade = (socket: Socket, status: number) => {
  socket.end(`HTTP/1.1 ${status} ${STATUS_CODES[status]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
};

/**
 * Starts the control channel of the native app: a WebSocket server on
 * 127.0.0.1 that takes one client at a time. The protocol is in
 * `macos/contract/protocol.md`.
 */
export async function startControlServer(options: ControlServerOptions): Promise<ControlServer> {
  const { token, logger } = options;
  const webSocketServer = new WebSocketServer({ noServer: true, maxPayload: maxFrameBytes, perMessageDeflate: false });
  let current: ControlConnection | undefined;

  const httpServer = createServer((_request, response) => {
    response.writeHead(426, { Connection: "close" }).end();
  });

  httpServer.on("upgrade", (request: IncomingMessage, socket: Socket, head: Buffer) => {
    socket.on("error", () => {});

    const status = authorizeUpgrade(request, token);

    if (status !== 101) {
      logger.warn(`[NATIVE-BRIDGE]: refused a control connection with HTTP ${status}`);
      rejectUpgrade(socket, status);

      return;
    }

    webSocketServer.handleUpgrade(request, socket, head, (webSocket) => {
      const previous = current;
      const connection = new ControlConnection(webSocket, options);

      current = connection;
      webSocket.on("close", () => {
        if (current === connection) {
          current = undefined;
        }
      });

      previous?.close(closeCodes.replaced, "Replaced by a newer connection");
      logger.info("[NATIVE-BRIDGE]: the native app connected to the control channel");
    });
  });

  await new Promise<void>((resolve, reject) => {
    httpServer.once("error", reject);
    httpServer.listen(options.port ?? 0, controlHost, () => {
      httpServer.off("error", reject);
      resolve();
    });
  });

  const { port } = httpServer.address() as AddressInfo;

  return {
    port,
    close: async () => {
      current?.close(closeCodes.stopping, "The sidecar is stopping");
      current = undefined;

      await new Promise<void>((resolve) => {
        webSocketServer.close(() => resolve());
      });
      await new Promise<void>((resolve) => {
        httpServer.close(() => resolve());
        httpServer.closeAllConnections();
      });
    },
  };
}
