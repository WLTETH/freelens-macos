/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import AppFeatures

@MainActor
@Suite struct WorkloadJobsCacheTests {
  @Test func dropsTheJobsOfASessionThatEnded() {
    let cache = WorkloadJobsCache()
    let first = ResourceKitFixtures.session()
    let kept = cache.objects(for: first)
    #expect(cache.objects(for: first) === kept)
    do {
      let short = ResourceKitFixtures.session()
      _ = cache.objects(for: short)
      #expect(cache.count == 2)
    }
    // The next read drops the entry of the session that ended.
    _ = cache.objects(for: first)
    #expect(cache.count == 1)
  }
}
