/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import installClusterHelmChartInjectable from "../../helm/helm-service/install-helm-chart.injectable";
import {
  clusterOf,
  getHelmBridgeChannelInjectable,
  optionalBoolean,
  optionalString,
  requiredString,
  textField,
} from "./helm-bridge-channel";

/**
 * Installs a chart, as `POST /v2/releases` does. Payload: `{ clusterId, chart,
 * version, namespace, values, name?, forceConflicts? }`, with `chart` as
 * `<repository>/<chart>`. The answer has the log of Helm and the name and
 * namespace of the new release.
 */
const helmInstallChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-install-channel",
  channel: "helm:install",
  getHandler: (di) => {
    const installHelmChart = di.inject(installClusterHelmChartInjectable);

    return (fields) =>
      installHelmChart(clusterOf(di, fields), {
        chart: requiredString(fields, "chart"),
        version: requiredString(fields, "version"),
        namespace: requiredString(fields, "namespace"),
        values: textField(fields, "values"),
        name: optionalString(fields, "name"),
        forceConflicts: optionalBoolean(fields, "forceConflicts"),
      });
  },
});

export default helmInstallChannelInjectable;
