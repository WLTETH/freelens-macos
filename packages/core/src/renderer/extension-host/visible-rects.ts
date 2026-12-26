/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import type { Rect } from "./native-messages";

/** The part of `rect` outside `hole`, as rectangles that do not overlap. */
const without = (rect: Rect, hole: Rect): Rect[] => {
  const left = Math.max(rect.x, hole.x);
  const top = Math.max(rect.y, hole.y);
  const right = Math.min(rect.x + rect.width, hole.x + hole.width);
  const bottom = Math.min(rect.y + rect.height, hole.y + hole.height);

  if (left >= right || top >= bottom) {
    return [rect];
  }

  return [
    { x: rect.x, y: rect.y, width: rect.width, height: top - rect.y },
    { x: rect.x, y: bottom, width: rect.width, height: rect.y + rect.height - bottom },
    { x: rect.x, y: top, width: left - rect.x, height: bottom - top },
    { x: right, y: top, width: rect.x + rect.width - right, height: bottom - top },
  ].filter(({ width, height }) => width > 0 && height > 0);
};

/**
 * The `clip-path` that cuts the occluders out of an element at `rect`, or
 * undefined when none covers it. The occluders may overlap.
 */
export function clipPathWithout(rect: Rect, occluders: Rect[]): string | undefined {
  const visible = occluders.reduce((parts, occluder) => parts.flatMap((part) => without(part, occluder)), [rect]);

  if (visible.length === 1 && visible[0] === rect) {
    return undefined;
  }

  const path = visible
    .map(({ x, y, width, height }) => `M${x - rect.x} ${y - rect.y}h${width}v${height}h${-width}z`)
    .join("");

  // An empty path clips nothing in some engines, so nothing is an empty box.
  return `path("${path || "M0 0z"}")`;
}
