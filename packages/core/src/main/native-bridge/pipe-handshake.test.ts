/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { closeSync, mkdtempSync, openSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { testCertificate, testCertificateSha256 } from "./__tests__/test-certificate";
import { certificateSha256, isHandshakeRequested, writePipeHandshake } from "./pipe-handshake";
import { decodePipeHandshake } from "./protocol";

import type { Mock } from "vitest";

import type { HandshakeFileSystem } from "./pipe-handshake";

const fixtureDirectory = join(__dirname, "../../../../../macos/contract/fixtures");
const handshake = decodePipeHandshake(readFileSync(join(fixtureDirectory, "handshake-pipe.json"), "utf8"));

describe("writing the pipe handshake", () => {
  let written: Buffer[];
  let fileSystem: HandshakeFileSystem & { closeSync: Mock<(fd: number) => void> };

  beforeEach(() => {
    written = [];
    fileSystem = {
      fstatSync: () => ({ isFIFO: () => true }),
      // Writes at most 10 bytes at a time, as a pipe may.
      writeSync: (_fd, buffer, offset) => {
        const chunk = Buffer.from(buffer.subarray(offset, offset + 10));

        written.push(chunk);

        return chunk.length;
      },
      closeSync: vi.fn(),
    };
  });

  it("writes the handshake as one line of JSON and closes the pipe", () => {
    writePipeHandshake(handshake, fileSystem);

    const text = Buffer.concat(written).toString("utf8");

    expect(text.endsWith("\n")).toBe(true);
    expect(text.slice(0, -1)).not.toContain("\n");
    expect(decodePipeHandshake(text.trim())).toEqual(handshake);
    expect(fileSystem.closeSync).toHaveBeenCalledWith(3);
  });

  it("refuses a descriptor that is not a pipe and writes nothing", () => {
    fileSystem.fstatSync = () => ({ isFIFO: () => false });

    expect(() => writePipeHandshake(handshake, fileSystem)).toThrow("File descriptor 3 is not a pipe");
    expect(written).toEqual([]);
    expect(fileSystem.closeSync).not.toHaveBeenCalled();
  });

  it("closes the pipe when the write fails", () => {
    fileSystem.writeSync = () => {
      throw new Error("EPIPE");
    };

    expect(() => writePipeHandshake(handshake, fileSystem)).toThrow("EPIPE");
    expect(fileSystem.closeSync).toHaveBeenCalledWith(3);
  });

  describe("with a real file", () => {
    let directory: string;

    beforeEach(() => {
      directory = mkdtempSync(join(tmpdir(), "pipe-handshake-"));
    });

    afterEach(() => {
      rmSync(directory, { recursive: true, force: true });
    });

    it("refuses a regular file", () => {
      const path = join(directory, "not-a-pipe");
      const fd = openSync(path, "w");

      try {
        expect(() => writePipeHandshake(handshake, undefined, fd)).toThrow(`File descriptor ${fd} is not a pipe`);
        expect(readFileSync(path, "utf8")).toBe("");
      } finally {
        closeSync(fd);
      }
    });
  });
});

describe("the certificate digest", () => {
  it("is the lowercase hex SHA-256 of the DER certificate, which the handshake accepts", () => {
    const digest = certificateSha256(testCertificate);

    expect(digest).toBe(testCertificateSha256);
    expect(() =>
      decodePipeHandshake(JSON.stringify({ ...handshake, proxy: { ...handshake.proxy, certificateSha256: digest } })),
    ).not.toThrow();
  });
});

describe("the request for the handshake", () => {
  it("is the argument --handshake-fd=3", () => {
    expect(isHandshakeRequested(["/path/to/Freelens", "--handshake-fd=3"])).toBe(true);
  });

  it.each([[[]], [["--handshake-fd=4"]], [["--handshake-fd", "3"]], [["--handshake-fd=03"]]])("is not %j", (args) => {
    expect(isHandshakeRequested(["/path/to/Freelens", ...args])).toBe(false);
  });
});
