/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import { extensionHostChannels } from "../../../common/extension-host/protocol";
import { nativeBridgeChannelInjectionToken } from "../native-bridge-channel-injection-token";
import extensionHostEnvironmentInjectable from "./environment.injectable";
import extensionHostFramesInjectable from "./frames.injectable";
import { listField, numberField, postOf, recordOf, textField, valueField } from "./payload";
import readExtensionHostFileInjectable from "./read-file.injectable";

import type { JsonValue } from "../protocol";

// The channels of the extension host on the control channel, for the frame
// contexts. Each one answers `null` where nothing else is said.

const requestChannel = (
  id: string,
  instantiate: (
    di: Parameters<Parameters<typeof getInjectable>[0]["instantiate"]>[0],
  ) => (payload: JsonValue) => unknown,
) =>
  getInjectable({
    id,
    instantiate: (di) => ({ id, request: instantiate(di) }),
    injectionToken: nativeBridgeChannelInjectionToken,
  });

export const openInjectable = requestChannel(extensionHostChannels.open, (di) => (payload) => {
  di.inject(extensionHostFramesInjectable).open(textField(recordOf(payload), "frame"));

  return di.inject(extensionHostEnvironmentInjectable);
});

export const closeInjectable = requestChannel(extensionHostChannels.close, (di) => (payload) => {
  di.inject(extensionHostFramesInjectable).close(textField(recordOf(payload), "frame"));
});

export const postInjectable = requestChannel(extensionHostChannels.post, (di) => (payload) => {
  const record = recordOf(payload);

  di.inject(extensionHostFramesInjectable).post(textField(record, "frame"), listField(record, "posts").map(postOf));
});

export const invokeInjectable = requestChannel(extensionHostChannels.invoke, (di) => (payload) => {
  const record = recordOf(payload);

  return di
    .inject(extensionHostFramesInjectable)
    .invoke(textField(record, "frame"), textField(record, "channel"), valueField(record, "args"));
});

export const syncInjectable = requestChannel(extensionHostChannels.sync, (di) => (payload) => {
  const record = recordOf(payload);
  const frames = di.inject(extensionHostFramesInjectable);
  const frame = textField(record, "frame");

  frames.post(frame, listField(record, "before").map(postOf));

  return frames.sync(frame, textField(record, "channel"), valueField(record, "args"));
});

export const partInjectable = requestChannel(extensionHostChannels.part, (di) => (payload) => {
  const record = recordOf(payload);

  di.inject(extensionHostFramesInjectable).addPart(
    textField(record, "frame"),
    textField(record, "parts"),
    numberField(record, "index"),
    textField(record, "data"),
  );
});

export const takePartInjectable = requestChannel(extensionHostChannels.takePart, (di) => (payload) => {
  const record = recordOf(payload);

  return di
    .inject(extensionHostFramesInjectable)
    .takePart(textField(record, "frame"), textField(record, "parts"), numberField(record, "index"));
});

export const readFileInjectable = requestChannel(extensionHostChannels.readFile, (di) => (payload) => {
  const record = recordOf(payload);

  return di.inject(readExtensionHostFileInjectable)(textField(record, "url"), numberField(record, "offset"));
});

export const messagesInjectable = getInjectable({
  id: extensionHostChannels.messages,
  instantiate: (di) => ({
    id: extensionHostChannels.messages,
    subscribe: (emit: (payload: unknown) => void) => di.inject(extensionHostFramesInjectable).listen(emit),
  }),
  injectionToken: nativeBridgeChannelInjectionToken,
});
