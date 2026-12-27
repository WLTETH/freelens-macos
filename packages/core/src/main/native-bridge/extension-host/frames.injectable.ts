/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { getRandomIdInjectionToken } from "@freelensapp/random";
import { getInjectable } from "@ogre-tools/injectable";
import {
  type ExtensionHostAnswer,
  type ExtensionHostFrameId,
  type ExtensionHostMessage,
  type ExtensionHostPost,
  type ExtensionHostValue,
  maxPartLength,
  rootFrameId,
  splitIntoParts,
} from "../../../common/extension-host/protocol";
import { decodeStructuredClone, encodeStructuredClone } from "../../../common/extension-host/structured-clone-json";
import ipcMainInjectionToken from "../../../common/ipc/ipc-main-injection-token";
import ipcMainInvokeHandlersInjectable from "../ipc-main-invoke-handlers.injectable";
import { navigationTapChannelId } from "../navigate-channel.injectable";
import sentMessageTapInjectable from "../sent-message-tap.injectable";
import subscriptionListenersInjectable, { type IpcListener } from "../subscription-listeners.injectable";

/**
 * The `processId` of the stand-in event of a frame context. Electron gives no
 * frame this id, so main can tell the frame contexts from its own frames.
 */
export const extensionHostProcessId = -1;

/** The `frameId` of the stand-in event of the root frame context. The others count up from it. */
export const extensionHostRootFrameId = 0;

interface Frame {
  readonly frameId: number;
  /** By channel, what stops the listener. */
  readonly listeners: Map<string, () => void>;
  lastSeq: number;
  /** Values that the frame is sending in parts, and values it is taking. */
  readonly incoming: Map<string, string[]>;
  readonly outgoing: Map<string, string[]>;
}

export interface ExtensionHostFrames {
  /** Starts a frame context. One that runs under the id is closed first. */
  open(frame: ExtensionHostFrameId): void;
  close(frame: ExtensionHostFrameId): void;
  post(frame: ExtensionHostFrameId, posts: ExtensionHostPost[]): void;
  /** Calls a handler of `ipcMain.handle`. */
  invoke(frame: ExtensionHostFrameId, channel: string, args: ExtensionHostValue): Promise<ExtensionHostAnswer>;
  /** Calls the `ipcMain.on` listeners, and answers the `returnValue` of the event. */
  sync(frame: ExtensionHostFrameId, channel: string, args: ExtensionHostValue): Promise<ExtensionHostAnswer>;
  addPart(frame: ExtensionHostFrameId, id: string, index: number, data: string): void;
  takePart(frame: ExtensionHostFrameId, id: string, index: number): string;
  /** Sends the messages of main to the frames to `emit`, until it is stopped. Closes all frames then. */
  listen(emit: (message: ExtensionHostMessage) => void): () => void;
}

/**
 * The IPC of the frame contexts of the extension host. A frame context has no
 * `ipcRenderer`, so its calls go to the handlers and listeners of `ipcMain`
 * here, with a stand-in event.
 */
const extensionHostFramesInjectable = getInjectable({
  id: "extension-host-frames",

  instantiate: (di): ExtensionHostFrames => {
    const ipcMain = di.inject(ipcMainInjectionToken);
    const invokeHandlers = di.inject(ipcMainInvokeHandlersInjectable);
    const subscriptionListeners = di.inject(subscriptionListenersInjectable);
    const sentMessages = di.inject(sentMessageTapInjectable);
    const getRandomId = di.inject(getRandomIdInjectionToken);
    const logger = di.inject(loggerInjectionToken);
    const frames = new Map<ExtensionHostFrameId, Frame>();
    let lastFrameId = extensionHostRootFrameId;
    let emitMessage: ((message: ExtensionHostMessage) => void) | undefined;

    const frameOf = (id: ExtensionHostFrameId) => {
      const frame = frames.get(id);

      if (!frame) {
        throw new Error(`The extension host frame "${id}" is not open`);
      }

      return frame;
    };

    const toValue = (frame: Frame, text: string): ExtensionHostValue => {
      if (text.length <= maxPartLength) {
        return { text };
      }

      const parts = splitIntoParts(text);
      const id = getRandomId();

      frame.outgoing.set(id, parts);

      return { parts: id, count: parts.length };
    };

    const argumentsOf = (frame: Frame, value: ExtensionHostValue): unknown[] => {
      let text: string;

      if ("text" in value) {
        text = value.text;
      } else {
        const parts = frame.incoming.get(value.parts) ?? [];

        frame.incoming.delete(value.parts);

        if (parts.length !== value.count || Object.keys(parts).length !== value.count) {
          throw new Error("A part of a value is missing");
        }

        text = parts.join("");
      }

      const args = decodeStructuredClone(text);

      if (!Array.isArray(args)) {
        throw new Error("The arguments are not a list");
      }

      // Spreading a sparse array would expand every hole into an argument.
      for (let index = 0; index < args.length; index++) {
        if (!Object.hasOwn(args, index)) {
          throw new Error("The argument list has holes");
        }
      }

      return args;
    };

    const emitTo = (id: ExtensionHostFrameId, channel: string, text: string) => {
      const frame = frames.get(id);

      if (frame && emitMessage) {
        emitMessage({ frame: id, channel, args: toValue(frame, text) });
      }
    };

    // As in Electron, where the sender is the web contents of the window: its
    // `send` reaches the main frame, from whichever frame the call came.
    const standInEvent = ({ frameId }: Frame) => {
      const send = (channel: string, ...args: unknown[]) => emitTo(rootFrameId, channel, encodeStructuredClone(args));

      return {
        processId: extensionHostProcessId,
        frameId,
        sender: { send },
        senderFrame: undefined,
        reply: send,
      };
    };

    const listenersOf = (channel: string) =>
      (ipcMain.listeners(channel) as IpcListener[]).filter((listener) => !subscriptionListeners.has(listener));

    const listen = (id: ExtensionHostFrameId, frame: Frame, channel: string) => {
      if (frame.listeners.has(channel)) {
        return;
      }

      // `broadcastMessage` calls the listeners in main too.
      const onBroadcast: IpcListener = (_event, ...args) => {
        try {
          emitTo(id, channel, encodeStructuredClone(args));
        } catch (error) {
          // The sender must not fail because of a frame.
          logger.error(`[EXTENSION-HOST]: failed to forward a message on "${channel}"`, error);
        }
      };

      subscriptionListeners.add(onBroadcast);
      ipcMain.on(channel, onBroadcast);
      frame.listeners.set(channel, () => {
        ipcMain.off(channel, onBroadcast);
        subscriptionListeners.delete(onBroadcast);
      });
    };

    const receive = (id: ExtensionHostFrameId, frame: Frame, { kind, channel, args }: ExtensionHostPost) => {
      switch (kind) {
        case "listen":
          listen(id, frame, channel);
          break;
        case "unlisten":
          frame.listeners.get(channel)?.();
          frame.listeners.delete(channel);
          break;
        case "send": {
          const values = args ? argumentsOf(frame, args) : [];

          for (const listener of listenersOf(channel)) {
            listener(standInEvent(frame), ...values);
          }
          break;
        }
      }
    };

    const close = (id: ExtensionHostFrameId) => {
      const frame = frames.get(id);

      frames.delete(id);
      frame?.listeners.forEach((stop) => stop());
    };

    const answer = async (frame: Frame, run: () => unknown): Promise<ExtensionHostAnswer> => {
      try {
        return { value: toValue(frame, encodeStructuredClone(await run())) };
      } catch (error) {
        return { error: String(error) };
      }
    };

    return {
      open: (id) => {
        close(id);
        frames.set(id, {
          frameId: id === rootFrameId ? extensionHostRootFrameId : ++lastFrameId,
          listeners: new Map(),
          lastSeq: 0,
          incoming: new Map(),
          outgoing: new Map(),
        });
      },

      close,

      post: (id, posts) => {
        const frame = frameOf(id);

        for (const post of posts) {
          // A synchronous request brings the posts that were still on their
          // way, which then arrive a second time.
          if (post.seq <= frame.lastSeq) {
            continue;
          }

          frame.lastSeq = post.seq;

          try {
            receive(id, frame, post);
          } catch (error) {
            logger.error(`[EXTENSION-HOST]: a "${post.kind}" on "${post.channel}" failed`, error);
          }
        }
      },

      invoke: (id, channel, args) => {
        const frame = frameOf(id);

        return answer(frame, () => {
          const handler = invokeHandlers.get(channel);

          if (!handler) {
            throw new Error(`No handler registered for '${channel}'`);
          }

          return handler(standInEvent(frame) as never, ...argumentsOf(frame, args));
        });
      },

      sync: (id, channel, args) => {
        const frame = frameOf(id);

        return answer(frame, () => {
          const listeners = listenersOf(channel);
          const values = argumentsOf(frame, args);

          if (listeners.length === 0) {
            throw new Error(`No listener registered for '${channel}'`);
          }

          // A listener may set the value later, and the frame waits until then.
          return new Promise((resolve) => {
            const event = Object.defineProperty(standInEvent(frame), "returnValue", { set: resolve });

            for (const listener of listeners) {
              listener(event, ...values);
            }
          });
        });
      },

      addPart: (id, partsId, index, data) => {
        const { incoming } = frameOf(id);
        const parts = incoming.get(partsId) ?? [];

        parts[index] = data;
        incoming.set(partsId, parts);
      },

      takePart: (id, partsId, index) => {
        const { outgoing } = frameOf(id);
        const parts = outgoing.get(partsId);

        if (parts?.[index] === undefined) {
          throw new Error("There is no such part");
        }

        if (index === parts.length - 1) {
          outgoing.delete(partsId);
        }

        return parts[index];
      },

      listen: (emit) => {
        emitMessage = emit;

        // Every frame gets every typed message, as in Electron, and drops what
        // it does not listen to. So a message right after the answer to a
        // synchronous request is not lost while the frame starts to listen.
        const stopTyped = sentMessages.listenToAll((channel, message) => {
          if (channel !== navigationTapChannelId && frames.size > 0) {
            const text = encodeStructuredClone([message]);

            for (const id of [...frames.keys()]) {
              emitTo(id, channel, text);
            }
          }
        });

        return () => {
          stopTyped();

          if (emitMessage === emit) {
            emitMessage = undefined;
            [...frames.keys()].forEach(close);
          }
        };
      },
    };
  },
});

export default extensionHostFramesInjectable;
