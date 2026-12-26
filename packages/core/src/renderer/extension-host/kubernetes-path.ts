/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { Fetch } from "@freelensapp/json-api";

import type { RequestHeader } from "../../common/extension-host/protocol";

/**
 * The address of a cluster for the frame: a path under its own origin, which
 * the scheme handler of the native app forwards to the freelens-proxy.
 */
export const clusterAddress = (origin: string, clusterId: string) => `${origin}/k8s/${encodeURIComponent(clusterId)}`;

/** The `fetch` of the frame, which adds the header to the requests to clusters alone. */
export const fetchWithRequestHeader =
  (origin: string, { name, value }: RequestHeader): Fetch =>
  (input, init) => {
    const url = new URL(input instanceof Request ? input.url : String(input), location.href);

    if (`${url.protocol}//${url.host}` !== origin || !url.pathname.startsWith("/k8s/")) {
      return globalThis.fetch(input, init as RequestInit);
    }

    const headers = new Headers((init?.headers as HeadersInit) ?? (input instanceof Request ? input.headers : {}));

    headers.set(name, value);

    return globalThis.fetch(input, { ...init, headers } as RequestInit);
  };
