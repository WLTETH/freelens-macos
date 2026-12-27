/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Testing

@testable import AppFeatures

/// The expected texts are the output of `cronstrue.toString(schedule, { verbose: true })`; a nil text
/// is a schedule cronstrue rejects.
@Suite struct CronDescriptionTests {
  static let cases: [(String, String?)] = [
    ("* * * * *", "Every minute, every hour, every day"),
    ("*/5 * * * *", "Every 5 minutes, every hour, every day"),
    (
      "*/7 * * * *",
      "Every 7 minutes, at 0, 7, 14, 21, 28, 35, 42, 49, and 56 minutes past the hour, every hour, every day"
    ),
    ("0 0 * * *", "At 12:00 AM, every day"),
    ("0 * * * *", "Every hour, every day"),
    ("30 2 * * *", "At 02:30 AM, every day"),
    ("0 9 * * 1-5", "At 09:00 AM, Monday through Friday"),
    ("0 0 1 * *", "At 12:00 AM, on day 1 of the month"),
    ("0 0 1 1 *", "At 12:00 AM, on day 1 of the month, only in January"),
    ("15 10 * * 1", "At 10:15 AM, only on Monday"),
    ("0 12 * * 0", "At 12:00 PM, only on Sunday"),
    ("0,30 * * * *", "At 0 and 30 minutes past the hour, every hour, every day"),
    ("0 0 31 2 *", "At 12:00 AM, on day 31 of the month, only in February"),
    ("@daily", "At 12:00 AM, every day"),
    ("@hourly", "Every hour, every day"),
    ("@weekly", "At 12:00 AM, only on Sunday"),
    ("@monthly", "At 12:00 AM, on day 1 of the month"),
    ("@yearly", "At 12:00 AM, on day 1 of the month, only in January"),
    ("@annually", "At 12:00 AM, on day 1 of the month, only in January"),
    ("@midnight", "At 12:00 AM, every day"),
    ("@reboot", "Run once, at startup"),
    ("*/15 9-17 * * *", "Every 15 minutes, between 09:00 AM and 05:59 PM, every day"),
    ("0 0 * * SUN", "At 12:00 AM, only on Sunday"),
    ("0 22 * * 1,3,5", "At 10:00 PM, only on Monday, Wednesday, and Friday"),
    ("0 0 1,15 * *", "At 12:00 AM, on day 1 and 15 of the month"),
    ("5 4 * * *", "At 04:05 AM, every day"),
    ("0 */2 * * *", "On the hour, every 2 hours, every day"),
    ("0 0 */2 * *", "At 12:00 AM, every 2 days in a month"),
    ("0 0 * 1-3 *", "At 12:00 AM, every day, January through March"),
    ("0 9 1 6 *", "At 09:00 AM, on day 1 of the month, only in June"),
    ("test", nil),
    ("* * * *", nil),
    ("0 0 * * 7", "At 12:00 AM, only on Sunday"),
    ("0 0 L * *", "At 12:00 AM, on the last day of the month"),
    ("10-20 * * * *", "Minutes 10 through 20 past the hour, every hour, every day"),
    ("0 8-18/2 * * *", "On the hour, every 2 hours, between 08:00 AM and 06:00 PM, every day"),
    ("23 0-20/2 * * *", "At 23 minutes past the hour, every 2 hours, between 12:00 AM and 08:59 PM, every day"),
    ("0 0 1 */3 *", "At 12:00 AM, on day 1 of the month, every 3 months"),
    ("59 23 * * 6", "At 11:59 PM, only on Saturday"),
    ("0 5 * * 1#2", "At 05:00 AM, on the second Monday of the month"),
    ("0 0 15W * *", "At 12:00 AM, on the weekday nearest day 15 of the month"),
    ("30 2 1 * 5", "At 02:30 AM, on day 1 of the month, and on Friday"),
    ("0 0 * * 5L", "At 12:00 AM, on the last Friday of the month"),
    ("0 9,17 * * *", "At 09:00 AM and 05:00 PM, every day"),
    ("0 6,12,18 * * *", "At 06:00 AM, 12:00 PM and 06:00 PM, every day"),
    ("30 8 * * MON-FRI", "At 08:30 AM, Monday through Friday"),
    ("0 0 1 JAN,JUL *", "At 12:00 AM, on day 1 of the month, only in January and July"),
    ("*/10 * * * * *", "Every 10 seconds, every minute, every hour, every day"),
    ("0 0 12 * * ? 2030", "At 12:00 PM, every day, only in 2030"),
    ("0 0 * * 1,2,3,4", "At 12:00 AM, only on Monday, Tuesday, Wednesday, and Thursday"),
    ("0 0 0 * *", nil),
    ("0 25 * * *", nil),
    ("*/0 * * * *", nil),
    ("@foo", nil),
    ("0 0 L-3 * *", "At 12:00 AM, 3 days before the last day of the month"),
    ("0 0 1,L * *", "At 12:00 AM, on day 1 and the last day of the month"),
  ]

  @Test(arguments: cases) func spellsOutTheScheduleLikeCronstrue(schedule: String, expected: String?) {
    if let expected {
      #expect((try? CronDescription.describe(schedule)) == expected)
      #expect(CronDescription.humanize(schedule) == expected)
    } else {
      #expect((try? CronDescription.describe(schedule)) == nil)
      #expect(CronDescription.humanize(schedule) == "Unrecognized cron expression syntax")
    }
  }

  @Test func describesTheScheduleInTheDetailsAndTheTooltip() {
    typealias F = WorkloadFixtures
    #expect(
      WorkloadLogic.scheduleDescription(of: F.cronJob(schedule: "*/5  * * * *"))
        == "*/5 * * * * (Every 5 minutes, every hour, every day)")
    #expect(
      WorkloadLogic.scheduleDescription(of: F.cronJob(schedule: "0   0 31 2 *"))
        == "0 0 31 2 * (At 12:00 AM, on day 31 of the month, only in February, never ran)")
    #expect(
      WorkloadLogic.scheduleDescription(of: F.cronJob(schedule: "nonsense"))
        == "nonsense (Unrecognized cron expression syntax)")
  }
}
