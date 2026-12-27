/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { ExtensionHostPost, ExtensionHostValue } from "../../../common/extension-host/protocol";
import type { JsonValue } from "../protocol";

// Reads the payloads of the extension host channels. A wrong payload fails
// the request with a message that names the field.

type JsonRecord = { [key: string]: JsonValue };

export const recordOf = (value: JsonValue): JsonRecord => {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new TypeError("The payload must be an object");
  }

  return value;
};

export const textField = (record: JsonRecord, name: string): string => {
  const value = record[name];

  if (typeof value !== "string") {
    throw new TypeError(`"${name}" must be a string`);
  }

  return value;
};

export const numberField = (record: JsonRecord, name: string): number => {
  const value = record[name];

  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) {
    throw new TypeError(`"${name}" must be a whole number from 0 up`);
  }

  return value;
};

export const listField = (record: JsonRecord, name: string): JsonValue[] => {
  const value = record[name];

  if (!Array.isArray(value)) {
    throw new TypeError(`"${name}" must be a list`);
  }

  return value;
};

export const valueField = (record: JsonRecord, name: string): ExtensionHostValue => {
  const value = recordOf(record[name] ?? null);

  return "text" in value
    ? { text: textField(value, "text") }
    : { parts: textField(value, "parts"), count: numberField(value, "count") };
};

export const postOf = (value: JsonValue): ExtensionHostPost => {
  const record = recordOf(value);
  const kind = textField(record, "kind");

  if (kind !== "listen" && kind !== "unlisten" && kind !== "send") {
    throw new TypeError(`Unknown kind ${JSON.stringify(kind)}`);
  }

  return {
    seq: numberField(record, "seq"),
    kind,
    channel: textField(record, "channel"),
    args: record.args === undefined ? undefined : valueField(record, "args"),
  };
};
