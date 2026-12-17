/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";

export type SentMessageListener = (message: unknown) => void;

export interface SentMessageTap {
  /** Calls `listener` with each message that main sends on the channel. */
  listen(channelId: string, listener: SentMessageListener): () => void;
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

      emit: (channelId, message) => {
        for (const listener of [...(listeners.get(channelId) ?? [])]) {
          try {
            listener(message);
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
