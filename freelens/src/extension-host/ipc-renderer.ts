/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import {
  decodeStructuredClone,
  type ExtensionHostAnswer,
  type ExtensionHostPost,
  type ExtensionHostValue,
  encodeStructuredClone,
  extensionHostChannels,
  maxPartLength,
  splitIntoParts,
} from "@freelensapp/core/extension-host/protocol";
import { EventEmitter } from "./node/events";

import type { Connection } from "./connection";

type Upload = { id: string; parts: string[] };

/**
 * The `ipcRenderer` of a frame context: the same calls as the one of Electron,
 * with the handlers and listeners of `ipcMain` in the sidecar at the other
 * end. Values are copied as by structured cloning. `MessagePort` objects and
 * transfer lists are not supported.
 */
export class IpcRenderer extends EventEmitter {
  readonly #connection: Connection;
  readonly #frame: string;
  // The posts that main may not have yet. A synchronous request takes another
  // way than they do, so it carries them too, and main skips the second copy.
  readonly #unconfirmed = new Map<ExtensionHostPost, Upload | undefined>();
  #lastSeq = 0;
  #delivered: Promise<void> = Promise.resolve();

  constructor(connection: Connection, frame: string) {
    super();
    this.#connection = connection;
    this.#frame = frame;

    connection.onEvent(({ channel, args }) => {
      const text = this.#take(args);

      this.#delivered = this.#delivered
        .then(async () => {
          const values = decodeStructuredClone(typeof text === "string" ? text : await text) as unknown[];

          this.emit(channel, { sender: this, ports: [] }, ...values);
        })
        // As an error in a listener of Electron: the next message still comes.
        .catch(reportError);
    });
  }

  // Arrow functions, as the ones of Electron work without their object too.
  readonly send = (channel: string, ...args: unknown[]): void => {
    const { value, upload } = this.#toValue(args);

    this.#post({ kind: "send", channel, args: value }, upload);
  };

  readonly invoke = async (channel: string, ...args: unknown[]): Promise<unknown> => {
    const { value, upload } = this.#toValue(args);

    this.#upload(upload);

    const answer = (await this.#connection.request(extensionHostChannels.invoke, {
      frame: this.#frame,
      channel,
      args: value,
    })) as ExtensionHostAnswer;
    // The messages that main sent before the answer come before it.
    const before = this.#delivered;

    if ("error" in answer) {
      await before;
      throw new Error(`Error invoking remote method '${channel}': ${answer.error}`);
    }

    const text = await this.#take(answer.value);

    await before;

    return decodeStructuredClone(text);
  };

  readonly sendSync = (channel: string, ...args: unknown[]): unknown => {
    const { value, upload } = this.#toValue(args);
    const requestSync = (name: string, payload: object) =>
      this.#connection.requestSync(name, { frame: this.#frame, ...payload });

    for (const { id, parts } of [...this.#unconfirmed.values(), upload].filter((upload) => upload !== undefined)) {
      parts.forEach((data, index) => requestSync(extensionHostChannels.part, { parts: id, index, data }));
    }

    const answer = requestSync(extensionHostChannels.sync, {
      before: [...this.#unconfirmed.keys()],
      channel,
      args: value,
    }) as ExtensionHostAnswer;

    if ("error" in answer) {
      throw new Error(`Error sending a synchronous message on '${channel}': ${answer.error}`);
    }

    const { value: result } = answer;

    return decodeStructuredClone(
      "text" in result
        ? result.text
        : Array.from({ length: result.count }, (_, index) =>
            requestSync(extensionHostChannels.takePart, { parts: result.parts, index }),
          ).join(""),
    );
  };

  protected override onListeningChange(channel: string | symbol, isListening: boolean): void {
    this.#post({ kind: isListening ? "listen" : "unlisten", channel: String(channel) });
  }

  #post(content: Omit<ExtensionHostPost, "seq">, upload?: Upload) {
    const post = { seq: ++this.#lastSeq, ...content };

    this.#upload(upload);
    this.#unconfirmed.set(post, upload);
    this.#connection
      .request(extensionHostChannels.post, { frame: this.#frame, posts: [post] })
      .catch(reportError)
      .finally(() => this.#unconfirmed.delete(post));
  }

  #toValue(args: unknown[]): { value: ExtensionHostValue; upload?: Upload } {
    const text = encodeStructuredClone(args);

    if (text.length <= maxPartLength) {
      return { value: { text } };
    }

    const upload = { id: crypto.randomUUID(), parts: splitIntoParts(text) };

    return { value: { parts: upload.id, count: upload.parts.length }, upload };
  }

  // The app relays the requests in order, so what uses the parts can follow at
  // once, and fails in main when one of them is missing.
  #upload(upload: Upload | undefined) {
    upload?.parts.forEach((data, index) => {
      this.#connection
        .request(extensionHostChannels.part, { frame: this.#frame, parts: upload.id, index, data })
        .catch(reportError);
    });
  }

  #take(value: ExtensionHostValue): string | Promise<string> {
    if ("text" in value) {
      return value.text;
    }

    return Promise.all(
      Array.from({ length: value.count }, (_, index) =>
        this.#connection.request(extensionHostChannels.takePart, { frame: this.#frame, parts: value.parts, index }),
      ),
    ).then((parts) => parts.join(""));
  }
}
