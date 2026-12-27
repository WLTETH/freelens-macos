/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import * as Mobx from "mobx";
import React from "react";

interface PublishedSingletons {
  React?: unknown;
  Mobx?: unknown;
}

/**
 * Fails when the extensions of the frame would get another React or mobx than
 * the one this code runs on. A second React throws when a component of an
 * extension renders, but a second mobx is silent: the host stops reacting to
 * what the extension changes.
 */
export function assertSingleInstances(published: PublishedSingletons | undefined): void {
  const wrong = [published?.React !== React && "React", published?.Mobx !== Mobx && "Mobx"].filter(Boolean);

  if (wrong.length > 0) {
    throw new Error(`FreelensExtensionApi does not publish the instance of the host of ${wrong.join(" and ")}`);
  }
}
