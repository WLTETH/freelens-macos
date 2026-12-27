/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { createHash, X509Certificate } from "node:crypto";
import { closeSync, fstatSync, writeSync } from "node:fs";

import type { PipeHandshake } from "./protocol";

/** The file descriptor of the pipe that the native app passes to the sidecar. */
export const handshakeDescriptor = 3;

/**
 * The argument with which the native app asks for the handshake. Without it,
 * file descriptor 3 is whatever the process opened first, which can be a pipe
 * of libuv or Chromium, so the sidecar writes nothing.
 */
export const handshakeArgument = `--handshake-fd=${handshakeDescriptor}`;

export const isHandshakeRequested = (args: readonly string[]) => args.includes(handshakeArgument);

/** The lowercase hex SHA-256 of the DER form of a PEM certificate. */
export function certificateSha256(pem: string): string {
  return createHash("sha256").update(new X509Certificate(pem).raw).digest("hex");
}

export interface HandshakeFileSystem {
  fstatSync(fd: number): { isFIFO(): boolean };
  writeSync(fd: number, buffer: Uint8Array, offset: number): number;
  closeSync(fd: number): void;
}

const nodeFileSystem: HandshakeFileSystem = { fstatSync, writeSync, closeSync };

/**
 * Writes the handshake as one line of JSON to the pipe on file descriptor 3,
 * and closes the pipe. It refuses a descriptor that is not a pipe, as a second
 * check after `isHandshakeRequested`. The error messages carry no token.
 */
export function writePipeHandshake(
  handshake: PipeHandshake,
  fileSystem: HandshakeFileSystem = nodeFileSystem,
  fd = handshakeDescriptor,
): void {
  if (!fileSystem.fstatSync(fd).isFIFO()) {
    throw new Error(`File descriptor ${fd} is not a pipe`);
  }

  const line = Buffer.from(`${JSON.stringify(handshake)}\n`, "utf8");

  try {
    for (let written = 0; written < line.length; ) {
      written += fileSystem.writeSync(fd, line, written);
    }
  } finally {
    fileSystem.closeSync(fd);
  }
}
