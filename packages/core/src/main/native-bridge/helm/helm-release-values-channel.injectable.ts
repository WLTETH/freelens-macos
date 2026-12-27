/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import getClusterHelmReleaseValuesInjectable from "../../helm/helm-service/get-helm-release-values.injectable";
import { clusterOf, getHelmBridgeChannelInjectable, optionalBoolean, requiredString } from "./helm-bridge-channel";

/**
 * The values of a release as YAML text, as `GET /v2/releases/:namespace/:name/values`
 * answers: the values the user supplied, or with `all` the ones of the chart
 * as well. Payload: `{ clusterId, name, namespace, all? }`.
 */
const helmReleaseValuesChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-release-values-channel",
  channel: "helm:release-values",
  getHandler: (di) => {
    const getHelmReleaseValues = di.inject(getClusterHelmReleaseValuesInjectable);

    return (fields) =>
      getHelmReleaseValues(clusterOf(di, fields), {
        name: requiredString(fields, "name"),
        namespace: requiredString(fields, "namespace"),
        all: optionalBoolean(fields, "all"),
      });
  },
});

export default helmReleaseValuesChannelInjectable;
