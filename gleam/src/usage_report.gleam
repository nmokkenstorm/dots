//// usage-report: record per-session context/spend into tmux @pb_usage and local state.

import argv
import dots/ansi.{type Color, Foam, Gold, Love, Subtle}
import dots/proc
import envoy
import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Kind {
  Claude
  Agy
}

pub type Usage {
  Usage(session_id: String, pct: Option(Int), cost: Option(Float))
}

pub fn main() -> Nil {
  case argv.load().arguments {
    ["claude"] -> run(Claude)
    ["agy"] -> run(Agy)
    _ -> {
      io.println_error("usage: usage-report <claude|agy>")
      proc.halt(2)
    }
  }
}

fn run(kind: Kind) -> Nil {
  let raw = string.trim(proc.read_stdin())
  case raw {
    "" -> Nil
    _ ->
      case parse_usage(kind, raw) {
        Error(Nil) -> Nil
        Ok(usage) -> {
          let root = state_dir()
          case kind {
            Claude ->
              case
                claude_account(
                  envoy.get("CLAUDE_CONFIG_DIR") |> option.from_result,
                ),
                usage.cost
              {
                "work", Some(cost) if cost >=. 0.0 ->
                  case safe_id(usage.session_id) {
                    "" -> Nil
                    id -> {
                      let path =
                        root <> "/claude-work-" <> proc.today_iso() <> "/" <> id
                      let _ =
                        proc.atomic_write(
                          path,
                          proc.format_fixed(cost, 6) <> "\n",
                        )
                      Nil
                    }
                  }
                _, _ -> Nil
              }
            Agy ->
              case proc.extract_json_object(raw, "quota") {
                Ok(quota_json) -> {
                  let _ =
                    proc.atomic_write(
                      root <> "/agy-quota.json",
                      quota_json <> "\n",
                    )
                  Nil
                }
                Error(Nil) -> Nil
              }
          }
          let seg = format_pane_usage(usage.pct, usage.cost)
          case envoy.get("TMUX_PANE") {
            Ok(pane_id) if pane_id != "" -> {
              let _ =
                proc.run_status("tmux", [
                  "set-option",
                  "-pq",
                  "-t",
                  pane_id,
                  "@pb_usage",
                  seg,
                ])
              Nil
            }
            _ -> Nil
          }
        }
      }
  }
}

pub fn parse_usage(kind: Kind, raw: String) -> Result(Usage, Nil) {
  let cost_field = case kind {
    Claude -> "total_cost_usd"
    Agy -> "total_usd"
  }
  let decoder = {
    use session_id <- decode.optional_field("session_id", "", decode.string)
    use pct <- decode.then(decode.optionally_at(
      ["context_window", "used_percentage"],
      None,
      decode.optional(number_decoder()),
    ))
    use cost <- decode.then(decode.optionally_at(
      ["cost", cost_field],
      None,
      decode.optional(number_decoder()),
    ))
    decode.success(Usage(
      session_id: session_id,
      pct: option.map(pct, float.truncate),
      cost: cost,
    ))
  }
  json.parse(raw, decoder) |> result.replace_error(Nil)
}

fn number_decoder() -> decode.Decoder(Float) {
  decode.one_of(decode.float, [decode.int |> decode.map(int.to_float)])
}

pub fn pct_color(pct: Int) -> Color {
  case pct {
    p if p >= 90 -> Love
    p if p >= 70 -> Gold
    _ -> Foam
  }
}

pub fn format_usd(amount: Float) -> String {
  let decimals = case amount >=. 10.0 {
    True -> 1
    False -> 2
  }
  "$" <> proc.format_fixed(amount, decimals)
}

pub fn format_pane_usage(pct: Option(Int), cost: Option(Float)) -> String {
  let pct_part = case pct {
    Some(p) -> {
      let clamped = int.max(0, int.min(100, p))
      [
        "#[fg="
        <> ansi.hex(pct_color(clamped))
        <> "]"
        <> int.to_string(clamped)
        <> "%#[default]",
      ]
    }
    None -> []
  }
  let cost_part = case cost {
    Some(c) if c >. 0.0 -> [
      "#[fg=" <> ansi.hex(Subtle) <> "]" <> format_usd(c) <> "#[default]",
    ]
    _ -> []
  }
  list.append(pct_part, cost_part) |> string.join(" ")
}

pub fn claude_account(config_dir: Option(String)) -> String {
  case config_dir {
    None -> "work"
    Some(raw) -> {
      let trimmed = trim_trailing_slashes(raw)
      case trimmed {
        "" -> "work"
        _ ->
          case string.split(trimmed, "/") |> list.last |> result.unwrap("") {
            ".claude" -> "work"
            base ->
              case string.starts_with(base, ".claude-") {
                True ->
                  case string.drop_start(base, 8) {
                    "" -> "work"
                    name -> name
                  }
                False -> base
              }
          }
      }
    }
  }
}

pub fn safe_id(raw: String) -> String {
  raw
  |> string.to_graphemes
  |> list.filter(fn(ch) {
    string.contains(
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-",
      ch,
    )
  })
  |> string.concat
}

fn state_dir() -> String {
  case envoy.get("USAGE_STATE_DIR") {
    Ok(override) if override != "" -> override
    _ ->
      case envoy.get("XDG_STATE_HOME") {
        Ok(xdg) if xdg != "" -> xdg <> "/usage"
        _ -> {
          let home = envoy.get("HOME") |> result.unwrap("")
          home <> "/.local/state/usage"
        }
      }
  }
}

fn trim_trailing_slashes(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> trim_trailing_slashes(string.drop_end(path, 1))
    False -> path
  }
}
