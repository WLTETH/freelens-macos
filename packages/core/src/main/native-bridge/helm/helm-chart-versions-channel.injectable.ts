/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import getHelmChartVersionsInjectable from "../../helm/helm-service/get-helm-chart-versions.injectable";
import { getHelmBridgeChannelInjectable, requiredString } from "./helm-bridge-channel";

/**
 * The versions of a chart, newest first, as `GET /v2/charts/:repo/:chart/versions`
 * answers. Payload: `{ repo, chart }`.
 */
const helmChartVersionsChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-chart-versions-channel",
  channel: "helm:chart-versions",
  getHandler: (di) => {
    const getHelmChartVersions = di.inject(getHelmChartVersionsInjectable);

    return async (fields) => {
      const repo = requiredString(fields, "repo");
      const chart = requiredString(fields, "chart");
      const versions = await getHelmChartVersions(repo, chart);

      if (!versions) {
        throw new Error(`Helm repository "${repo}" has no chart "${chart}"`);
      }

      return versions;
    };
  },
});

export default helmChartVersionsChannelInjectable;
