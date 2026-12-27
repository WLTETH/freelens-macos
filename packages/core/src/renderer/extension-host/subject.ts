/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { createKubeApiURL } from "@freelensapp/kube-api";
import { KubeObject } from "@freelensapp/kube-object";
import { getInjectable } from "@ogre-tools/injectable";
import catalogCategoryRegistryInjectable from "../../common/catalog/category-registry.injectable";
import apiManagerInjectable from "../../common/k8s-api/api-manager/manager.injectable";
import catalogEntityRegistryInjectable from "../api/catalog/entity/registry.injectable";

import type { KubeJsonApiData } from "@freelensapp/kube-object";

import type { Subject } from "./native-messages";
import type { SubjectProps } from "./registrations";

/**
 * Looks up what a {@link Subject} names. It answers undefined while an entity
 * or a category is not there, so that a component never renders without it. The
 * same `object` of a message always gives the same `KubeObject`.
 */
export const resolveSubjectInjectable = getInjectable({
  id: "extension-host-resolve-subject",

  instantiate: (di) => {
    const objects = new WeakMap<KubeJsonApiData, KubeObject>();

    // The class that the API of the kind names, so that a component gets the
    // methods of its class, as it does from a store.
    const toKubeObject = (data: KubeJsonApiData) => {
      const known = objects.get(data);

      if (known) {
        return known;
      }

      const api = di.inject(apiManagerInjectable).getApiByKind(data.kind, data.apiVersion);
      const { name, namespace, selfLink } = data.metadata;
      const metadata = {
        ...data.metadata,
        selfLink:
          selfLink ||
          (api
            ? createKubeApiURL({
                apiPrefix: api.apiPrefix,
                apiVersion: api.apiVersionWithGroup,
                resource: api.apiResource,
                namespace,
                name,
              })
            : ""),
      };
      const object = new (api?.objectConstructor ?? KubeObject)({ ...data, metadata } as never) as KubeObject;

      objects.set(data, object);

      return object;
    };

    return ({ object, toolbar, entityId, category, value, column }: Subject): SubjectProps | undefined => {
      const props: SubjectProps = {};

      if (object) {
        props.object = toKubeObject(object);
      }

      if (toolbar !== undefined) {
        props.toolbar = toolbar;
      }

      if (entityId !== undefined) {
        props.entity = di.inject(catalogEntityRegistryInjectable).getById(entityId);

        if (!props.entity) {
          return undefined;
        }
      }

      if (category) {
        props.category = di.inject(catalogCategoryRegistryInjectable).getForGroupKind(category.group, category.kind);

        if (!props.category) {
          return undefined;
        }
      }

      if (column) {
        props.column = column;
        props.value = value;
      }

      return props;
    };
  },
});
