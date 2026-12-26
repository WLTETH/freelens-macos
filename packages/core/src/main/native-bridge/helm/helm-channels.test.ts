/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it, vi } from "vitest";
import getClusterByIdInjectable from "../../../features/cluster/storage/common/get-by-id.injectable";
import { getDiForUnitTesting } from "../../getDiForUnitTesting";
import deleteClusterHelmReleaseInjectable from "../../helm/helm-service/delete-helm-release.injectable";
import getHelmChartReadmeInjectable from "../../helm/helm-service/get-helm-chart-readme.injectable";
import getHelmChartValuesInjectable from "../../helm/helm-service/get-helm-chart-values.injectable";
import getHelmChartVersionsInjectable from "../../helm/helm-service/get-helm-chart-versions.injectable";
import getClusterHelmReleaseHistoryInjectable from "../../helm/helm-service/get-helm-release-history.injectable";
import getClusterHelmReleaseValuesInjectable from "../../helm/helm-service/get-helm-release-values.injectable";
import installClusterHelmChartInjectable from "../../helm/helm-service/install-helm-chart.injectable";
import listHelmChartsInjectable from "../../helm/helm-service/list-helm-charts.injectable";
import rollbackClusterHelmReleaseInjectable from "../../helm/helm-service/rollback-helm-release.injectable";
import updateHelmReleaseInjectable from "../../helm/helm-service/update-helm-release.injectable";
import { nativeBridgeChannelInjectionToken } from "../native-bridge-channel-injection-token";
import { describeHelmError } from "./helm-bridge-channel";

import type { DiContainer } from "@ogre-tools/injectable";

import type { Cluster } from "../../../common/cluster/cluster";
import type { ListedHelmRelease } from "../../../features/helm-releases/common/channels";
import type { NativeBridgeChannel } from "../native-bridge-channel-injection-token";

const fixtureDirectory = join(__dirname, "../../../../../../macos/contract/fixtures/helm");

interface Fixture {
  channel: string;
  request: Record<string, unknown>;
  response: { callWasSuccessful: boolean; response?: unknown; error?: string };
}

const read = (name: string): Fixture => JSON.parse(readFileSync(join(fixtureDirectory, name), "utf8"));

const cluster = { id: "c-1" } as Cluster;

describe("the Helm channels of the native bridge", () => {
  let di: DiContainer;
  let calls: Record<string, unknown[]>;

  const channel = (id: string): NativeBridgeChannel => {
    const found = di.injectMany(nativeBridgeChannelInjectionToken).find((candidate) => candidate.id === id);

    if (!found) {
      throw new Error(`no channel ${id}`);
    }

    return found;
  };

  // Each action of main answers with what the fixture says, and records its arguments.
  const stub = (fixture: Fixture) => {
    const answer = fixture.response.response;
    const record = (name: string, result: unknown): never =>
      (async (...args: unknown[]) => {
        calls[name] = args;

        return result;
      }) as never;
    const stubs: Record<string, () => void> = {
      "helm:charts": () => di.override(listHelmChartsInjectable, () => record("charts", answer)),
      "helm:chart-versions": () => di.override(getHelmChartVersionsInjectable, () => record("versions", answer)),
      "helm:chart-readme": () =>
        di.override(getHelmChartReadmeInjectable, () =>
          record("readme", { callWasSuccessful: true, response: answer }),
        ),
      "helm:chart-values": () =>
        di.override(getHelmChartValuesInjectable, () =>
          record("values", { callWasSuccessful: true, response: answer }),
        ),
      "helm:release-history": () =>
        di.override(getClusterHelmReleaseHistoryInjectable, () => record("history", answer)),
      "helm:release-values": () => di.override(getClusterHelmReleaseValuesInjectable, () => record("values", answer)),
      "helm:install": () => di.override(installClusterHelmChartInjectable, () => record("install", answer)),
      "helm:update": () => di.override(updateHelmReleaseInjectable, () => record("update", answer)),
      "helm:rollback": () => di.override(rollbackClusterHelmReleaseInjectable, () => record("rollback", undefined)),
      "helm:delete": () => di.override(deleteClusterHelmReleaseInjectable, () => record("delete", answer)),
    };

    stubs[fixture.channel]?.();
  };

  beforeEach(() => {
    di = getDiForUnitTesting();
    calls = {};
    di.override(getClusterByIdInjectable, () => (id: string) => (id === "c-1" ? cluster : undefined));
  });

  const fixtureNames = readdirSync(fixtureDirectory).filter(
    (name) => name.endsWith(".json") && !["failure.json", "releases.json", "release.json"].includes(name),
  );

  it.each(fixtureNames)("answers the fixture %s", async (name) => {
    const fixture = read(name);

    stub(fixture);

    expect(await channel(fixture.channel).request?.(fixture.request as never)).toEqual(fixture.response);
  });

  it("hands the cluster and the fields of the request to the action", async () => {
    const fixture = read("update.json");

    stub(fixture);
    await channel(fixture.channel).request?.(fixture.request as never);

    expect(calls.update).toEqual([
      cluster,
      "web",
      "default",
      { chart: "bitnami/nginx", version: "18.2.4", values: "replicaCount: 2\n", forceConflicts: true },
    ]);
  });

  it("installs without a name, which makes Helm generate one", async () => {
    const fixture = read("install.json");

    stub(fixture);
    await channel("helm:install").request?.({ ...fixture.request, name: undefined } as never);

    expect(calls.install).toEqual([
      cluster,
      {
        chart: "bitnami/nginx",
        version: "18.2.4",
        namespace: "default",
        values: "replicaCount: 1\n",
        name: undefined,
        forceConflicts: false,
      },
    ]);
  });

  it("answers the failure of Helm as text", async () => {
    const fixture = read("failure.json");

    di.override(rollbackClusterHelmReleaseInjectable, () => async () => {
      throw Object.assign(new Error("Command failed"), { stderr: "Error: release has no 9\n" });
    });

    expect(await channel(fixture.channel).request?.(fixture.request as never)).toEqual(fixture.response);
  });

  it("answers an unknown cluster as a failure", async () => {
    expect(await channel("helm:delete").request?.({ clusterId: "nope", name: "a", namespace: "b" })).toEqual({
      callWasSuccessful: false,
      error: 'Cluster with id "nope" not found',
    });
  });

  it("answers a payload without a required field as a failure", async () => {
    expect(await channel("helm:rollback").request?.({ clusterId: "c-1", name: "a", namespace: "b" })).toEqual({
      callWasSuccessful: false,
      error: 'The payload must have an integer "revision"',
    });
    expect(await channel("helm:charts").request?.(null)).toEqual({
      callWasSuccessful: false,
      error: "The payload must be an object",
    });
  });

  it("answers a repository that is not active as a failure", async () => {
    di.override(getHelmChartReadmeInjectable, () => async () => undefined);
    di.override(getHelmChartVersionsInjectable, () => async () => undefined);

    expect(await channel("helm:chart-readme").request?.({ repo: "gone", chart: "nginx" })).toEqual({
      callWasSuccessful: false,
      error: 'Helm repository "gone" is not active',
    });
    expect(await channel("helm:chart-versions").request?.({ repo: "gone", chart: "nginx" })).toEqual({
      callWasSuccessful: false,
      error: 'Helm repository "gone" has no chart "nginx"',
    });
  });

  it("answers a failed command of Helm for the readme with its text", async () => {
    di.override(getHelmChartReadmeInjectable, () => async () => ({
      callWasSuccessful: false as const,
      error: Object.assign(new Error("exit 1"), { stderr: "Error: chart not found" }),
    }));

    expect(await channel("helm:chart-readme").request?.({ repo: "bitnami", chart: "nope" })).toEqual({
      callWasSuccessful: false,
      error: "Error: chart not found",
    });
  });

  it("answers the newest version of each chart only, which keeps a large index under the limit of a frame", async () => {
    const version = (index: number) => ({
      apiVersion: "v2",
      name: "chart",
      version: `1.0.${index}`,
      description: "d".repeat(900),
      urls: ["https://example.test/chart.tgz"],
      keywords: ["a", "b", "c"],
    });
    const versions = Array.from({ length: 250 }, (_, index) => version(250 - index));
    const index = Object.fromEntries(
      ["bitnami", "other"].map((repository) => [
        repository,
        Object.fromEntries(Array.from({ length: 150 }, (_, chart) => [`chart-${chart}`, versions])),
      ]),
    );

    // All the versions are over the limit of 16 MiB of a frame of the bridge.
    expect(JSON.stringify(index).length).toBeGreaterThan(16 * 1024 * 1024);
    di.override(listHelmChartsInjectable, () => (async () => index) as never);

    const answer = await channel("helm:charts").request?.({});

    expect(JSON.stringify(answer).length).toBeLessThan(1024 * 1024);
    expect(answer).toMatchObject({ callWasSuccessful: true });

    const table = (answer as { response: Record<string, Record<string, { version: string }[]>> }).response;

    expect(Object.keys(table)).toEqual(["bitnami", "other"]);
    expect(Object.keys(table.bitnami)).toHaveLength(150);
    expect(table.bitnami["chart-7"]).toEqual([versions[0]]);
  });

  it("does not need a cluster for the charts", async () => {
    const list = vi.fn(async () => ({}));

    di.override(listHelmChartsInjectable, () => list);

    expect(await channel("helm:charts").request?.({})).toEqual({ callWasSuccessful: true, response: {} });
    expect(list).toHaveBeenCalledOnce();
  });
});

describe("the fixtures of the channels that main has already", () => {
  it("lists the releases as ListedHelmRelease", () => {
    const fixture = read("releases.json");
    const releases = fixture.response.response as ListedHelmRelease[];

    expect(Object.keys(releases[0]).sort()).toEqual(
      ["app_version", "chart", "name", "namespace", "revision", "status", "updated"].sort(),
    );
  });

  it("gets a release with its resources and its listed row", () => {
    const fixture = read("release.json");
    const release = fixture.response.response as { listed: ListedHelmRelease; resources: unknown[] };

    expect(release.listed.name).toBe("web");
    expect(release.resources).toHaveLength(3);
  });
});

describe("describing a failure of Helm", () => {
  it("prefers the stderr of the command, then the message", () => {
    expect(describeHelmError("plain")).toBe("plain");
    expect(describeHelmError({ stderr: " Error: x \n", message: "Command failed" })).toBe("Error: x");
    expect(describeHelmError(new Error("boom"))).toBe("boom");
    expect(describeHelmError(42)).toBe("42");
  });
});
