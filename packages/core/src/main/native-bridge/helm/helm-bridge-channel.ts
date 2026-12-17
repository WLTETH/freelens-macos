/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { getInjectable } from "@ogre-tools/injectable";
import getClusterByIdInjectable from "../../../features/cluster/storage/common/get-by-id.injectable";
import { nativeBridgeChannelInjectionToken } from "../native-bridge-channel-injection-token";

import type { DiContainerForInjection } from "@ogre-tools/injectable";

import type { Cluster } from "../../../common/cluster/cluster";
import type { NativeBridgeChannel } from "../native-bridge-channel-injection-token";

/**
 * What every Helm channel of the native bridge answers: the `Result` the typed
 * channels of main use, so that the app gets the text of a failure instead of
 * an `handler-failed` frame.
 */
export type HelmBridgeResult<Response> =
  | { callWasSuccessful: true; response: Response }
  | { callWasSuccessful: false; error: string };

/**
 * The text of a failure of Helm. `execHelm` fails with the error of the child
 * process, whose `message` does not serialize but whose `stderr` is what Helm
 * said.
 */
export function describeHelmError(error: unknown): string {
  if (typeof error === "string") {
    return error;
  }

  if (typeof error === "object" && error !== null) {
    const { stderr, message } = error as { stderr?: unknown; message?: unknown };

    if (typeof stderr === "string" && stderr.trim()) {
      return stderr.trim();
    }

    if (typeof message === "string" && message) {
      return message;
    }
  }

  return String(error);
}

type Payload = Record<string, unknown>;

/** The payload of a request as an object, or an error. */
export function payloadFields(payload: unknown): Payload {
  if (typeof payload === "object" && payload !== null && !Array.isArray(payload)) {
    return payload as Payload;
  }

  throw new Error("The payload must be an object");
}

export function requiredString(fields: Payload, name: string): string {
  const value = fields[name];

  if (typeof value !== "string" || value === "") {
    throw new Error(`The payload must have a non-empty string "${name}"`);
  }

  return value;
}

/** A string that may be empty, such as the values of a chart. */
export function textField(fields: Payload, name: string): string {
  const value = fields[name];

  if (typeof value !== "string") {
    throw new Error(`The payload must have a string "${name}"`);
  }

  return value;
}

export function optionalString(fields: Payload, name: string): string | undefined {
  const value = fields[name];

  if (value === undefined || value === null || value === "") {
    return undefined;
  }

  if (typeof value !== "string") {
    throw new Error(`"${name}" of the payload must be a string`);
  }

  return value;
}

export function optionalBoolean(fields: Payload, name: string): boolean | undefined {
  const value = fields[name];

  if (value === undefined || value === null) {
    return undefined;
  }

  if (typeof value !== "boolean") {
    throw new Error(`"${name}" of the payload must be a boolean`);
  }

  return value;
}

export function requiredInteger(fields: Payload, name: string): number {
  const value = fields[name];

  if (typeof value !== "number" || !Number.isInteger(value)) {
    throw new Error(`The payload must have an integer "${name}"`);
  }

  return value;
}

/** The cluster the payload names with `clusterId`. */
export function clusterOf(di: DiContainerForInjection, fields: Payload): Cluster {
  const clusterId = requiredString(fields, "clusterId");
  const cluster = di.inject(getClusterByIdInjectable)(clusterId);

  if (!cluster) {
    throw new Error(`Cluster with id "${clusterId}" not found`);
  }

  return cluster;
}

interface HelmBridgeChannelOptions {
  /** The id of the injectable. */
  id: string;
  /** The name of the channel the app requests. */
  channel: string;
  /** Gets what the channel needs, once; the function it returns answers a request. */
  getHandler: (di: DiContainerForInjection) => (fields: Payload) => unknown;
}

/**
 * A request channel of the native bridge for one Helm action. The payload is an
 * object, and the answer is a `HelmBridgeResult`.
 */
export const getHelmBridgeChannelInjectable = ({ id, channel, getHandler }: HelmBridgeChannelOptions) =>
  getInjectable({
    id: `native-bridge-${id}`,

    instantiate: (di): NativeBridgeChannel => {
      const handle = getHandler(di);

      return {
        id: channel,

        request: async (payload): Promise<HelmBridgeResult<unknown>> => {
          try {
            return { callWasSuccessful: true, response: await handle(payloadFields(payload)) };
          } catch (error) {
            return { callWasSuccessful: false, error: describeHelmError(error) };
          }
        },
      };
    },

    injectionToken: nativeBridgeChannelInjectionToken,
  });
