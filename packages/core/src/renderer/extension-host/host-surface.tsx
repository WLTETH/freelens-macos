/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { ErrorBoundary } from "@freelensapp/error-boundary";
import { withInjectables } from "@ogre-tools/injectable-react";
import { observer } from "mobx-react";
import { useEffect, useRef } from "react";
import { type NativeApp, nativeAppInjectionToken } from "./native-app-injection-token";
import { NativeMenus } from "./native-menu-source";
import { registrationsInjectable } from "./registration-list";
import { type MountedSlot, slotsInjectable } from "./slots";
import { resolveSubjectInjectable } from "./subject";
import { clipPathWithout } from "./visible-rects";

import type { IComputedValue } from "mobx";

import type { Subject } from "./native-messages";
import type { NativeRegistration, SubjectProps } from "./registrations";

export const hostSurfaceId = "extension-host-surface";

type Slots = ReturnType<(typeof slotsInjectable)["instantiate"]>;

interface Dependencies {
  slots: Slots;
  nativeApp: NativeApp;
  registrations: IComputedValue<Map<string, NativeRegistration>>;
  resolveSubject: (subject: Subject) => SubjectProps | undefined;
}

const SlotContent = observer(({ mounted, registrations, resolveSubject }: Dependencies & { mounted: MountedSlot }) => {
  const Component = registrations.get().get(mounted.registration)?.components[mounted.component];
  const props = resolveSubject(mounted.subject);

  // Both can come later than the slot, and go before it.
  return Component && props ? (
    <ErrorBoundary>
      <Component {...props} />
    </ErrorBoundary>
  ) : null;
});

const Slot = observer((props: Dependencies & { mounted: MountedSlot }) => {
  const { slots, nativeApp, mounted } = props;
  const element = useRef<HTMLDivElement>(null);
  const layout = slots.layouts.get(mounted.slot);
  const isIntrinsic = (layout?.width ?? null) === null || (layout?.height ?? null) === null;

  useEffect(() => {
    if (!isIntrinsic) {
      return undefined;
    }

    const observer = new ResizeObserver(() => {
      const { width, height } = element.current!.getBoundingClientRect();

      nativeApp.send({ type: "slot-size", slot: mounted.slot, width, height });
    });

    observer.observe(element.current!);

    return () => observer.disconnect();
  }, [isIntrinsic]);

  return (
    <div
      ref={element}
      data-slot={mounted.slot}
      style={{
        position: "absolute",
        left: layout?.x ?? 0,
        top: layout?.y ?? 0,
        width: layout?.width ?? "max-content",
        height: layout?.height ?? "max-content",
        visibility: layout ? undefined : "hidden",
      }}
    >
      <SlotContent {...props} />
    </div>
  );
});

const SlotGroup = observer((props: Dependencies & { group: string }) => {
  const { group, slots } = props;
  const layout = slots.groups.get(group);
  const { x = 0, y = 0, width = 0, height = 0 } = layout?.clip ?? {};

  return (
    <div
      data-slot-group={group}
      style={{
        position: "fixed",
        left: x,
        top: y,
        width,
        height,
        overflow: "hidden",
        visibility: layout ? undefined : "hidden",
        clipPath: layout && clipPathWithout(layout.clip, slots.occluders.get()),
      }}
    >
      <div
        style={{
          position: "absolute",
          width: "100%",
          height: "100%",
          transform: `translate(${-(layout?.offset.x ?? 0)}px, ${-(layout?.offset.y ?? 0)}px)`,
        }}
      >
        <SlotsOfGroup {...props} />
      </div>
    </div>
  );
});

// Apart from the group, so that a scroll renders the group alone.
const SlotsOfGroup = observer((props: Dependencies & { group: string }) => (
  <>
    {[...props.slots.mounted.values()]
      .filter(({ group }) => group === props.group)
      .map((mounted) => (
        <Slot key={mounted.slot} {...props} mounted={mounted} />
      ))}
  </>
));

const NonInjectedHostSurface = observer((props: Dependencies) => (
  <div id={hostSurfaceId}>
    {[...new Set([...props.slots.mounted.values()].map(({ group }) => group))].map((group) => (
      <SlotGroup key={group} {...props} group={group} />
    ))}
    <NativeMenus />
  </div>
));

/**
 * Everything of a frame context that the native app places: the slots, each
 * in its group. They are one React tree, as the views of a frame are in the
 * Electron app.
 */
export const HostSurface = withInjectables<Dependencies>(NonInjectedHostSurface, {
  getProps: (di) => ({
    slots: di.inject(slotsInjectable),
    nativeApp: di.inject(nativeAppInjectionToken),
    registrations: di.inject(registrationsInjectable),
    resolveSubject: di.inject(resolveSubjectInjectable),
  }),
});
