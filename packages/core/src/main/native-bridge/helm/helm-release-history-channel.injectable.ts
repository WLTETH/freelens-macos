/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import getClusterHelmReleaseHistoryInjectable from "../../helm/helm-service/get-helm-release-history.injectable";
import { clusterOf, getHelmBridgeChannelInjectable, requiredString } from "./helm-bridge-channel";

/**
 * The revisions of a release, as `GET /v2/releases/:namespace/:name/history`
 * answers. Payload: `{ clusterId, name, namespace }`.
 */
const helmReleaseHistoryChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-release-history-channel",
  channel: "helm:release-history",
  getHandler: (di) => {
    const getHelmReleaseHistory = di.inject(getClusterHelmReleaseHistoryInjectable);

    return (fields) =>
      getHelmReleaseHistory(clusterOf(di, fields), {
        name: requiredString(fields, "name"),
        namespace: requiredString(fields, "namespace"),
      });
  },
});

export default helmReleaseHistoryChannelInjectable;
