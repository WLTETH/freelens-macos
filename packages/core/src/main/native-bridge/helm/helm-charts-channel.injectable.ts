/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import listHelmChartsInjectable from "../../helm/helm-service/list-helm-charts.injectable";
import { getHelmBridgeChannelInjectable } from "./helm-bridge-channel";

/**
 * The charts of the active repositories, as `GET /v2/charts` answers: for each
 * repository a table from the name of a chart to its versions. Payload: `{}`.
 */
const helmChartsChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-charts-channel",
  channel: "helm:charts",
  getHandler: (di) => {
    const listHelmCharts = di.inject(listHelmChartsInjectable);

    return () => listHelmCharts();
  },
});

export default helmChartsChannelInjectable;
