/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import getHelmChartValuesInjectable from "../../helm/helm-service/get-helm-chart-values.injectable";
import { getHelmBridgeChannelInjectable, optionalString, requiredString } from "./helm-bridge-channel";

/**
 * The values of a chart as text, as `GET /v2/charts/:repo/:chart/values` answers.
 * Payload: `{ repo, chart, version? }`.
 */
const helmChartValuesChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-chart-values-channel",
  channel: "helm:chart-values",
  getHandler: (di) => {
    const getHelmChartValues = di.inject(getHelmChartValuesInjectable);

    return async (fields) => {
      const repo = requiredString(fields, "repo");
      const result = await getHelmChartValues(repo, requiredString(fields, "chart"), optionalString(fields, "version"));

      if (!result) {
        throw new Error(`Helm repository "${repo}" is not active`);
      }

      if (!result.callWasSuccessful) {
        throw result.error;
      }

      return result.response;
    };
  },
});

export default helmChartValuesChannelInjectable;
