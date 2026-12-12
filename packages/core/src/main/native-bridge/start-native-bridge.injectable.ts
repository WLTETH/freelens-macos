/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { afterApplicationIsLoadedInjectionToken } from "@freelensapp/application";
import { loggerInjectionToken } from "@freelensapp/logger";
import { getInjectable } from "@ogre-tools/injectable";
import freelensProxyCertificateInjectable from "../../common/certificate/freelens-proxy-certificate.injectable";
import { buildVersionInitializable } from "../../features/vars/build-version/common/token";
import freelensProxyPortInjectable from "../freelens-proxy/freelens-proxy-port.injectable";
import freelensProxyTokenInjectable from "../freelens-proxy/freelens-proxy-token.injectable";
import isHeadlessSidecarInjectable from "../start-main-application/headless-sidecar/is-headless-sidecar.injectable";
import randomBytesInjectable from "../utils/random-bytes.injectable";
import controlChannelHandlersInjectable from "./control-channel-handlers.injectable";
import { controlHost, startControlServer } from "./control-server";
import nativeBridgeServerInjectable from "./native-bridge-server.injectable";
import { certificateSha256 } from "./pipe-handshake";
import { protocolVersion } from "./protocol";
import writePipeHandshakeInjectable from "./write-pipe-handshake.injectable";

/**
 * Starts the control channel of the headless sidecar once the application is
 * loaded, and hands its port and token, with the port, token and certificate
 * of freelens-proxy, to the native app over the pipe on file descriptor 3.
 */
const startNativeBridgeInjectable = getInjectable({
  id: "start-native-bridge",

  instantiate: (di) => ({
    run: async () => {
      if (!di.inject(isHeadlessSidecarInjectable)) {
        return;
      }

      const logger = di.inject(loggerInjectionToken);
      const token = di.inject(randomBytesInjectable)(32).toString("base64url");

      const server = await startControlServer({
        token,
        sidecarVersion: di.inject(buildVersionInitializable.stateToken),
        handlers: di.inject(controlChannelHandlersInjectable),
        logger,
      });

      di.inject(nativeBridgeServerInjectable).server = server;
      logger.info(`[NATIVE-BRIDGE]: control channel listens on ${controlHost}:${server.port}`);

      try {
        di.inject(writePipeHandshakeInjectable)({
          type: "sidecar-ready",
          protocolVersion,
          control: { host: controlHost, port: server.port, token },
          proxy: {
            port: di.inject(freelensProxyPortInjectable).get(),
            token: di.inject(freelensProxyTokenInjectable).value,
            certificateSha256: certificateSha256(di.inject(freelensProxyCertificateInjectable).get().cert),
          },
        });
        logger.info("[NATIVE-BRIDGE]: wrote the handshake to the native app");
      } catch (error) {
        // Without the pipe no one can connect, but the sidecar keeps running,
        // for example when someone starts it by hand to read its log.
        logger.error(
          `[NATIVE-BRIDGE]: cannot write the handshake: ${error instanceof Error ? error.message : String(error)}`,
        );
      }
    },
  }),

  injectionToken: afterApplicationIsLoadedInjectionToken,
});

export default startNativeBridgeInjectable;
