/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import { process } from "./globals";

/** The home directory and the name of the user are values of main. */
export const userInfo = () => ({ uid: -1, gid: -1, username: "", homedir: "", shell: process.env.SHELL ?? null });
