/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { hostSurfaceId } from "./host-surface";

import type { NativeApp } from "./native-app-injection-token";
import type { Rect } from "./native-messages";

// What the user can see or click of an element: its box, or the boxes in it
// when it has none itself, as a container without a size.
const rectsOf = (element: Element): Rect[] => {
  const { visibility, display, pointerEvents } = getComputedStyle(element);

  if (display === "none") {
    return [];
  }

  const { x, y, width, height } = element.getBoundingClientRect();

  return width > 0 && height > 0 && visibility !== "hidden" && pointerEvents !== "none"
    ? [{ x, y, width, height }]
    : [...element.children].flatMap(rectsOf);
};

/**
 * Tells the native app where the frame paints outside the slots, so that the
 * clicks there reach the web view: menus, tooltips and dialogs render into the
 * body, and notifications next to the surface of the slots.
 */
export function reportOverlays(nativeApp: NativeApp): () => void {
  const root = document.getElementById("app");
  let sent = "[]";
  let frame: number | undefined;

  const report = () => {
    frame = undefined;

    const rects = [...document.body.children, ...(root?.children ?? [])]
      .filter((element) => element !== root && element.id !== hostSurfaceId)
      .flatMap(rectsOf);
    const text = JSON.stringify(rects);

    if (text !== sent) {
      sent = text;
      nativeApp.send({ type: "overlays", rects });
    }
  };

  const schedule = () => {
    frame ??= requestAnimationFrame(report);
  };

  const observer = new MutationObserver(schedule);
  const events = ["resize", "scroll", "transitionend", "animationend"];

  observer.observe(document.body, { subtree: true, childList: true, attributes: true, characterData: true });
  events.forEach((event) => window.addEventListener(event, schedule, true));

  return () => {
    observer.disconnect();
    events.forEach((event) => window.removeEventListener(event, schedule, true));

    if (frame !== undefined) {
      cancelAnimationFrame(frame);
    }
  };
}
