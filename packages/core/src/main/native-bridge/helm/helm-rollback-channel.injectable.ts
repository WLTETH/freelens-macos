/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import rollbackClusterHelmReleaseInjectable from "../../helm/helm-service/rollback-helm-release.injectable";
import { clusterOf, getHelmBridgeChannelInjectable, requiredInteger, requiredString } from "./helm-bridge-channel";

/**
 * Rolls a release back to a revision, as `PUT /v2/releases/:namespace/:name/rollback`
 * does. Payload: `{ clusterId, name, namespace, revision }`.
 */
const helmRollbackChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-rollback-channel",
  channel: "helm:rollback",
  getHandler: (di) => {
    const rollbackHelmRelease = di.inject(rollbackClusterHelmReleaseInjectable);

    return async (fields) => {
      await rollbackHelmRelease(clusterOf(di, fields), {
        name: requiredString(fields, "name"),
        namespace: requiredString(fields, "namespace"),
        revision: requiredInteger(fields, "revision"),
      });

      return null;
    };
  },
});

export default helmRollbackChannelInjectable;
