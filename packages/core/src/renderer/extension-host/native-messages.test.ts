/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// One example of each message, for the Swift side to decode. The compiler
// wants an example of a new message here, and the test wants it in the file.

import { describe, it } from "vitest";
import {
  extensionHostChannels,
  extensionHostVersion,
  type FrameTransportMessage,
  type NativeTransportMessage,
} from "../../common/extension-host/protocol";
import { encodeStructuredClone } from "../../common/extension-host/structured-clone-json";
import { expectToMatchFixture } from "./__tests__/contract-fixture";

import type { FrameToNativeMessage, NativeToFrameMessage } from "./native-messages";

type Examples<Message extends { type: string }> = {
  [Type in Message["type"]]: Extract<Message, { type: Type }>[];
};

const pod = {
  apiVersion: "v1",
  kind: "Pod",
  metadata: { name: "some-pod", namespace: "default", uid: "some-uid", resourceVersion: "1", selfLink: "" },
};

const frameToNative: Examples<FrameTransportMessage | FrameToNativeMessage> = {
  hello: [{ type: "hello", version: extensionHostVersion }],
  request: [
    {
      type: "request",
      id: "1",
      channel: extensionHostChannels.invoke,
      payload: { frame: "root", channel: "some-channel", args: { text: encodeStructuredClone(["a", undefined]) } },
    },
  ],
  ready: [{ type: "ready" }],
  failed: [{ type: "failed", error: "some error" }],
  registrations: [{ type: "registrations", registrations: [] }],
  "slot-size": [{ type: "slot-size", slot: "some-slot", width: 120.5, height: 20 }],
  overlays: [{ type: "overlays", rects: [{ x: 0, y: 0, width: 100, height: 50 }] }],
  navigate: [
    { type: "navigate", action: "push", url: "/extension/some-extension/page?a=b", state: null },
    { type: "navigate", action: "replace", url: "/", state: encodeStructuredClone({ a: 1 }) },
  ],
  go: [{ type: "go", delta: -1 }],
  "open-external": [{ type: "open-external", url: "https://example.com/" }],
  result: [
    { type: "result", id: "some-call", error: null },
    { type: "result", id: "some-call", error: "Error: wrong" },
  ],
  "menu-items": [
    {
      type: "menu-items",
      menu: "some-menu",
      source: "some-extension:kubeObjectMenuItems:0",
      items: [
        { id: "1", title: "Material", disabled: false, icon: { material: "star" } },
        { id: "2", title: "SVG", disabled: true, icon: { svg: "<svg></svg>" } },
        { id: "3", title: "None", disabled: false, icon: null },
      ],
    },
  ],
};

const nativeToFrame: Examples<NativeTransportMessage | NativeToFrameMessage> = {
  start: [
    { type: "start", version: extensionHostVersion, requestHeader: { name: "x-freelens-host", value: "random" } },
  ],
  response: [
    { type: "response", id: "1", ok: true, payload: { value: { text: "1" } } },
    { type: "response", id: "1", ok: false, error: { code: "handler-failed", message: "wrong" } },
  ],
  event: [{ type: "event", payload: { frame: "root", channel: "some-channel", args: { text: '["a",1,"0","a"]' } } }],
  mount: [
    {
      type: "mount",
      slot: "some-slot",
      group: "some-group",
      registration: "some-extension:kubeObjectMenuItems:0",
      component: "MenuItem",
      subject: { object: pod, toolbar: true },
    },
  ],
  update: [
    { type: "update", slot: "some-slot", subject: { entityId: "some-entity" } },
    { type: "update", slot: "some-slot", subject: { category: { group: "entity.k8slens.dev", kind: "WebLink" } } },
    {
      type: "update",
      slot: "some-slot",
      subject: { object: pod, value: 1, column: { name: "Replicas", type: "integer", jsonPath: ".spec.replicas" } },
    },
  ],
  unmount: [{ type: "unmount", slot: "some-slot" }],
  layout: [
    {
      type: "layout",
      groups: [{ id: "some-group", clip: { x: 0, y: 0, width: 300, height: 200 }, offset: { x: 0, y: 10 } }],
      slots: [{ slot: "some-slot", x: 0, y: 40, width: 300, height: null }],
      occluders: [{ x: 200, y: 0, width: 100, height: 200 }],
    },
  ],
  scroll: [{ type: "scroll", group: "some-group", offset: { x: 0, y: 12.5 } }],
  call: [{ type: "call", id: "some-call", registration: "some-extension:commands:0", callback: "action", subject: {} }],
  route: [
    { type: "route", action: "push", url: "/catalog", state: null },
    { type: "route", action: "pop", url: "/", state: encodeStructuredClone({ a: 1 }) },
  ],
  "pointer-down": [{ type: "pointer-down" }],
  "open-menu": [{ type: "open-menu", menu: "some-menu", object: pod }],
  "click-menu-item": [{ type: "click-menu-item", menu: "some-menu", source: "kubeObjectHandlers", item: "1" }],
  "close-menu": [{ type: "close-menu", menu: "some-menu" }],
};

describe("the messages between the extension host and the native app", () => {
  it.each([
    ["frame-to-native.json", frameToNative],
    ["native-to-frame.json", nativeToFrame],
  ])("has an example of each in %s", (name, examples) => {
    expectToMatchFixture(name, Object.values(examples).flat());
  });
});
