//// usage-report: record per-session context/spend into tmux @pb_usage and local state.

import argv
import dots/ansi.{type Color, Foam, Gold, Love, Subtle}
import dots/env
import dots/proc
import dots/time
import dots/tmux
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
    ["claude"] -> record(Claude, proc.read_stdin())
    ["agy"] -> record(Agy, proc.read_stdin())
    _ -> {
      io.println_error("usage: usage-report <claude|agy>")
      proc.halt(2)
    }
  }
}

/// Parse a raw JSON usage payload, update local state, and set tmux @pb_usage.
pub fn record(kind: Kind, raw_input: String) -> Nil {
  let raw = string.trim(raw_input)
  case raw {
    "" -> Nil
    _ ->
      case parse_usage(kind, raw) {
        Error(Nil) -> Nil
        Ok(usage) -> {
          let root = env.state_dir("USAGE_STATE_DIR", "usage")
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
                        root <> "/claude-work-" <> time.today_iso() <> "/" <> id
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
          case tmux.current_pane() {
            Some(pane_id) -> {
              let _ = tmux.set_pane_option(pane_id, "@pb_usage", seg)
              Nil
            }
            None -> Nil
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
  let ctx_decoder = {
    use pct <- decode.optional_field(
      "used_percentage",
      None,
      decode.optional(number_decoder()),
    )
    decode.success(pct)
  }
  let cost_decoder = {
    use cost <- decode.optional_field(
      cost_field,
      None,
      decode.optional(number_decoder()),
    )
    decode.success(cost)
  }
  let decoder = {
    use session_id <- decode.optional_field(
      "session_id",
      None,
      decode.optional(decode.string),
    )
    use ctx <- decode.optional_field(
      "context_window",
      None,
      decode.optional(ctx_decoder),
    )
    use cost <- decode.optional_field(
      "cost",
      None,
      decode.optional(cost_decoder),
    )
    decode.success(Usage(
      session_id: option.unwrap(session_id, ""),
      pct: option.flatten(ctx) |> option.map(float.truncate),
      cost: option.flatten(cost),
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
    Some(raw) ->
      case env.base_name(raw) {
        "" | ".claude" -> "work"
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
