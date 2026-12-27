/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import listHelmChartsInjectable from "../../helm/helm-service/list-helm-charts.injectable";
import { getHelmBridgeChannelInjectable } from "./helm-bridge-channel";

/**
 * The charts of the active repositories, as `GET /v2/charts` answers: for each
 * repository a table from the name of a chart to its versions, but with the
 * newest version only. The list shows that one alone, and all the versions of a
 * large repository are over the limit of a frame of the bridge. The versions of
 * one chart come from `helm:chart-versions`. Payload: `{}`.
 */
const helmChartsChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-charts-channel",
  channel: "helm:charts",
  getHandler: (di) => {
    const listHelmCharts = di.inject(listHelmChartsInjectable);

    return async () => {
      const repositories = await listHelmCharts();

      return Object.fromEntries(
        Object.entries(repositories).map(([repository, charts]) => [
          repository,
          Object.fromEntries(Object.entries(charts).map(([name, versions]) => [name, versions.slice(0, 1)])),
        ]),
      );
    };
  },
});

export default helmChartsChannelInjectable;
