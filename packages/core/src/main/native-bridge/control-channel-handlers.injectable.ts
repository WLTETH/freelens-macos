/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import {
  messageChannelListenerInjectionToken,
  requestChannelListenerInjectionToken,
  syncRequestChannelListenerInjectionToken,
} from "@freelensapp/messaging";
import { getInjectable } from "@ogre-tools/injectable";
import { computedInjectManyInjectionToken } from "@ogre-tools/injectable-extension-for-mobx";
import ipcMainInjectionToken from "../../common/ipc/ipc-main-injection-token";
import { toJS } from "../../common/utils/toJS";
import { ChannelNotFoundError } from "./control-server";
import ipcMainInvokeHandlersInjectable from "./ipc-main-invoke-handlers.injectable";
import { nativeBridgeChannelInjectionToken } from "./native-bridge-channel-injection-token";
import sentMessageTapInjectable from "./sent-message-tap.injectable";

import type { ControlChannelHandlers } from "./control-server";
import type { JsonValue } from "./protocol";

// What a handler of `ipcMain` gets as its event when the native app calls it:
// the same as `broadcastMessage` gives the listeners in main. There is no
// renderer frame behind the call.
const eventWithoutSender = {
  processId: undefined,
  frameId: undefined,
  sender: undefined,
  senderFrame: undefined,
} as never;

/**
 * The arguments of a channel that is not a typed channel of the DI container:
 * the elements of the payload when it is an array, or else the payload alone.
 */
const argumentsOf = (payload: JsonValue): unknown[] => (Array.isArray(payload) ? payload : [payload]);

type IpcListener = (...args: any[]) => void;

/**
 * Forwards the control channel of the native app to the channels of main.
 *
 * - A request goes to the native bridge channel, the request channel or the
 *   sync request channel of the name, or else to the `ipcMain.handle` handler
 *   of the name.
 * - A message goes to the message channel listeners of the name, or else to
 *   the `ipcMain.on` listeners of the name.
 * - A subscription gets the native bridge channel of the name, or else every
 *   message that main sends on the channel: the message of a typed message
 *   channel, or the argument list of a `broadcastMessage`.
 */
const controlChannelHandlersInjectable = getInjectable({
  id: "native-bridge-control-channel-handlers",

  instantiate: (di): ControlChannelHandlers => {
    const computedInjectMany = di.inject(computedInjectManyInjectionToken);
    const nativeBridgeChannels = computedInjectMany(nativeBridgeChannelInjectionToken);
    const requestListeners = computedInjectMany(requestChannelListenerInjectionToken);
    const syncRequestListeners = computedInjectMany(syncRequestChannelListenerInjectionToken);
    const messageListeners = computedInjectMany(messageChannelListenerInjectionToken);
    const invokeHandlers = di.inject(ipcMainInvokeHandlersInjectable);
    const ipcMain = di.inject(ipcMainInjectionToken);
    const sentMessages = di.inject(sentMessageTapInjectable);
    // The listeners of the subscriptions, which a message from the app skips.
    const subscriptionListeners = new WeakSet<IpcListener>();

    const nativeBridgeChannel = (channel: string) => nativeBridgeChannels.get().find(({ id }) => id === channel);

    return {
      request: async (channel, payload) => {
        const own = nativeBridgeChannel(channel)?.request;

        if (own) {
          return toJS(await own(payload));
        }

        const typed =
          requestListeners.get().find((listener) => listener.channel.id === channel) ??
          syncRequestListeners.get().find((listener) => listener.channel.id === channel);

        if (typed) {
          return toJS(await typed.handler(payload));
        }

        const handler = invokeHandlers.get(channel);

        if (handler) {
          return toJS(await handler(eventWithoutSender, ...argumentsOf(payload)));
        }

        throw new ChannelNotFoundError(channel);
      },

      message: (channel, payload) => {
        const typed = messageListeners.get().filter((listener) => listener.channel.id === channel);

        if (typed.length > 0) {
          typed.forEach((listener) => listener.handler(payload));

          return;
        }

        const listeners = (ipcMain.listeners(channel) as IpcListener[]).filter(
          (listener) => !subscriptionListeners.has(listener),
        );

        if (listeners.length === 0) {
          throw new ChannelNotFoundError(channel);
        }

        listeners.forEach((listener) => listener(eventWithoutSender, ...argumentsOf(payload)));
      },

      subscribe: (channel, emit) => {
        const own = nativeBridgeChannel(channel)?.subscribe;

        if (own) {
          return own((payload) => emit(toJS(payload)));
        }

        if (!channel) {
          throw new ChannelNotFoundError(channel);
        }

        const onBroadcast: IpcListener = (_event, ...args) => emit(toJS(args));

        subscriptionListeners.add(onBroadcast);
        ipcMain.on(channel, onBroadcast);

        const stopTyped = sentMessages.listen(channel, (message) => emit(toJS(message)));

        return () => {
          ipcMain.off(channel, onBroadcast);
          subscriptionListeners.delete(onBroadcast);
          stopTyped();
        };
      },
    };
  },
});

export default controlChannelHandlersInjectable;
