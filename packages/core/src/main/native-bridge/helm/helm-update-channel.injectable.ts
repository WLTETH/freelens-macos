/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import updateHelmReleaseInjectable from "../../helm/helm-service/update-helm-release.injectable";
import {
  clusterOf,
  getHelmBridgeChannelInjectable,
  optionalBoolean,
  requiredString,
  textField,
} from "./helm-bridge-channel";

/**
 * Upgrades a release, as `PUT /v2/releases/:namespace/:name` does. Payload:
 * `{ clusterId, name, namespace, chart, version, values, forceConflicts? }`, with
 * `chart` as `<repository>/<chart>`. The answer has the log of Helm and the
 * release as `get-helm-release` gives it.
 */
const helmUpdateChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-update-channel",
  channel: "helm:update",
  getHandler: (di) => {
    const updateHelmRelease = di.inject(updateHelmReleaseInjectable);

    return (fields) =>
      updateHelmRelease(clusterOf(di, fields), requiredString(fields, "name"), requiredString(fields, "namespace"), {
        chart: requiredString(fields, "chart"),
        version: requiredString(fields, "version"),
        values: textField(fields, "values"),
        forceConflicts: optionalBoolean(fields, "forceConflicts"),
      });
  },
});

export default helmUpdateChannelInjectable;
