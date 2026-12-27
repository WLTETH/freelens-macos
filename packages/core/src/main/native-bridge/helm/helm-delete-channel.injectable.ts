/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import deleteClusterHelmReleaseInjectable from "../../helm/helm-service/delete-helm-release.injectable";
import { clusterOf, getHelmBridgeChannelInjectable, requiredString } from "./helm-bridge-channel";

/**
 * Removes a release, as `DELETE /v2/releases/:namespace/:name` does. Payload:
 * `{ clusterId, name, namespace }`. The answer is the text of Helm.
 */
const helmDeleteChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-delete-channel",
  channel: "helm:delete",
  getHandler: (di) => {
    const deleteHelmRelease = di.inject(deleteClusterHelmReleaseInjectable);

    return (fields) =>
      deleteHelmRelease(clusterOf(di, fields), {
        name: requiredString(fields, "name"),
        namespace: requiredString(fields, "namespace"),
      });
  },
});

export default helmDeleteChannelInjectable;
