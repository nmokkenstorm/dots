//// Pure local timestamp formatting: compact column labels and relative ages.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string

pub type LocalTime {
  LocalTime(
    epoch: Int,
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    weekday: Int,
  )
}

/// Fixed 6-character column timestamp: "15:35 " for today, "Dec 19" for older plays.
pub fn short(played: Option(LocalTime), now: LocalTime) -> String {
  case played {
    None -> "--:-- "
    Some(at) ->
      case same_day(at, now) {
        True -> hhmm(at) <> " "
        False -> month_name(at.month) <> " " <> pad2_space(at.day)
      }
  }
}

/// Full inspector timestamp: "Mon Dec 21, 15:35 (14m ago)".
pub fn full(played: Option(LocalTime), now: LocalTime) -> String {
  case played {
    None -> "time unknown"
    Some(at) -> {
      let base =
        weekday_name(at.weekday)
        <> " "
        <> month_name(at.month)
        <> " "
        <> int.to_string(at.day)
        <> ", "
        <> hhmm(at)
      case relative(now.epoch - at.epoch) {
        Some(ago) -> base <> " (" <> ago <> ")"
        None -> base
      }
    }
  }
}

fn same_day(a: LocalTime, b: LocalTime) -> Bool {
  a.year == b.year && a.month == b.month && a.day == b.day
}

fn hhmm(at: LocalTime) -> String {
  pad2_zero(at.hour) <> ":" <> pad2_zero(at.minute)
}

fn relative(diff_seconds: Int) -> Option(String) {
  case diff_seconds {
    d if d < 0 -> None
    d if d < 60 -> Some("just now")
    d if d < 3600 -> Some(int.to_string(d / 60) <> "m ago")
    d if d < 86_400 -> Some(int.to_string(d / 3600) <> "h ago")
    d -> Some(int.to_string(d / 86_400) <> "d ago")
  }
}

fn pad2_zero(n: Int) -> String {
  string.pad_start(int.to_string(n), 2, "0")
}

fn pad2_space(n: Int) -> String {
  string.pad_start(int.to_string(n), 2, " ")
}

fn month_name(month: Int) -> String {
  case month {
    1 -> "Jan"
    2 -> "Feb"
    3 -> "Mar"
    4 -> "Apr"
    5 -> "May"
    6 -> "Jun"
    7 -> "Jul"
    8 -> "Aug"
    9 -> "Sep"
    10 -> "Oct"
    11 -> "Nov"
    12 -> "Dec"
    _ -> "???"
  }
}

fn weekday_name(weekday: Int) -> String {
  case weekday {
    1 -> "Mon"
    2 -> "Tue"
    3 -> "Wed"
    4 -> "Thu"
    5 -> "Fri"
    6 -> "Sat"
    7 -> "Sun"
    _ -> "???"
  }
}
