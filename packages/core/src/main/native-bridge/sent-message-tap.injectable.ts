/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";

export type SentMessageListener = (message: unknown) => void;
export type AnySentMessageListener = (channelId: string, message: unknown) => void;

export interface SentMessageTap {
  /** Calls `listener` with each message that main sends on the channel. */
  listen(channelId: string, listener: SentMessageListener): () => void;
  /** Calls `listener` with each message that main sends on any channel. */
  listenToAll(listener: AnySentMessageListener): () => void;
  emit(channelId: string, message: unknown): void;
}

/**
 * The messages that main sends to the renderer on typed message channels, for
 * the subscriptions of the native app. `tap-sent-messages.injectable.ts`
 * feeds it.
 */
const sentMessageTapInjectable = getInjectable({
  id: "native-bridge-sent-message-tap",

  instantiate: (di): SentMessageTap => {
    const logger = di.inject(loggerInjectionToken);
    const listeners = new Map<string, Set<SentMessageListener>>();
    const listenersToAll = new Set<AnySentMessageListener>();

    return {
      listen: (channelId, listener) => {
        const forChannel = listeners.get(channelId) ?? new Set();

        listeners.set(channelId, forChannel);
        forChannel.add(listener);

        return () => {
          forChannel.delete(listener);

          if (forChannel.size === 0 && listeners.get(channelId) === forChannel) {
            listeners.delete(channelId);
          }
        };
      },

      listenToAll: (listener) => {
        listenersToAll.add(listener);

        return () => void listenersToAll.delete(listener);
      },

      emit: (channelId, message) => {
        const calls = [
          ...[...(listeners.get(channelId) ?? [])].map((listener) => () => listener(message)),
          ...[...listenersToAll].map((listener) => () => listener(channelId, message)),
        ];

        for (const call of calls) {
          try {
            call();
          } catch (error) {
            // The sender must not fail because of the native app.
            logger.error(`[NATIVE-BRIDGE]: failed to forward a message on "${channelId}"`, error);
          }
        }
      },
    };
  },
});

export default sentMessageTapInjectable;
