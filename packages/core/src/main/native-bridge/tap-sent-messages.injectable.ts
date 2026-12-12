/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import {
  type MessageChannel,
  type SendMessageToChannel,
  sendMessageToChannelInjectionToken,
} from "@freelensapp/messaging";
import { getInjectable2, instantiationDecoratorToken } from "@ogre-tools/injectable";
import sentMessageTapInjectable from "./sent-message-tap.injectable";

/**
 * Passes each message that main sends on a typed message channel to the
 * subscriptions of the native app too. The sending to the renderer stays as
 * it is.
 */
const tapSentMessagesInjectable = getInjectable2({
  id: "native-bridge-tap-sent-messages",
  instantiate: () => () => (targetInstantiate) => (di, param) => {
    const send = targetInstantiate(di, param);
    const tap = di.inject(sentMessageTapInjectable);

    return ((channel: MessageChannel<unknown>, message?: unknown) => {
      send(channel, message);
      tap.emit(channel.id, message);
    }) as SendMessageToChannel;
  },
  injectionToken: instantiationDecoratorToken.for(sendMessageToChannelInjectionToken),
});

export default tapSentMessagesInjectable;
