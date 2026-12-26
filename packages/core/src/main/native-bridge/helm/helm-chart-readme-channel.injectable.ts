/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import getHelmChartReadmeInjectable from "../../helm/helm-service/get-helm-chart-readme.injectable";
import { getHelmBridgeChannelInjectable, optionalString, requiredString } from "./helm-bridge-channel";

/**
 * The readme of a chart as text, as `GET /v2/charts/:repo/:chart/readme` answers.
 * Payload: `{ repo, chart, version? }`.
 */
const helmChartReadmeChannelInjectable = getHelmBridgeChannelInjectable({
  id: "helm-chart-readme-channel",
  channel: "helm:chart-readme",
  getHandler: (di) => {
    const getHelmChartReadme = di.inject(getHelmChartReadmeInjectable);

    return async (fields) => {
      const repo = requiredString(fields, "repo");
      const result = await getHelmChartReadme(repo, requiredString(fields, "chart"), optionalString(fields, "version"));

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

export default helmChartReadmeChannelInjectable;
