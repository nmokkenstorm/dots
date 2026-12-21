import gleam/option.{None, Some}
import teal_review/time.{LocalTime}

pub fn short_timestamp_test() {
  let now = LocalTime(1_000_000, 2026, 12, 21, 15, 50, 1)
  let today = LocalTime(999_100, 2026, 12, 21, 15, 35, 1)
  let older = LocalTime(800_000, 2026, 12, 19, 9, 5, 6)
  let single_digit_day = LocalTime(500_000, 2026, 12, 4, 22, 10, 5)

  assert time.short(Some(today), now) == "15:35 "
  assert time.short(Some(older), now) == "Dec 19"
  assert time.short(Some(single_digit_day), now) == "Dec  4"
  assert time.short(None, now) == "--:-- "
}

pub fn full_timestamp_relative_ages_test() {
  let now = LocalTime(1_000_000, 2026, 12, 21, 15, 50, 1)
  let just_now = LocalTime(999_970, 2026, 12, 21, 15, 49, 1)
  let mins_ago = LocalTime(999_100, 2026, 12, 21, 15, 35, 1)
  let hours_ago = LocalTime(989_200, 2026, 12, 21, 12, 50, 1)
  let days_ago = LocalTime(827_200, 2026, 12, 19, 15, 50, 6)

  assert time.full(Some(just_now), now) == "Mon Dec 21, 15:49 (just now)"
  assert time.full(Some(mins_ago), now) == "Mon Dec 21, 15:35 (15m ago)"
  assert time.full(Some(hours_ago), now) == "Mon Dec 21, 12:50 (3h ago)"
  assert time.full(Some(days_ago), now) == "Sat Dec 19, 15:50 (2d ago)"
  assert time.full(None, now) == "time unknown"
}
