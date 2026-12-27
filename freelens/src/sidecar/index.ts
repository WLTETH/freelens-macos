/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

// The entry of the headless sidecar of the native macOS app. It is the main
// process of the Electron app, unchanged, with the headless flag set first:
// no windows, no tray and no Dock icon. The native app shows all of them.
//
// The order of the two imports matters: an ES module evaluates its imports in
// order, so the flag is set before main.js runs.

import "./mark-headless-sidecar";
import "../main/index";
