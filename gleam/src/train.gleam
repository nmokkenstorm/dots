//// train: run and watch multi-step merge/release trains.

import argv
import dots/proc
import envoy
import gleam/dict
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import train/model.{type Step, Done, Live, NeedsUser, Pending}
import train/store
import train/watch

pub fn main() -> Nil {
  let exit_code = dispatch(argv.load().arguments)
  case exit_code {
    0 -> Nil
    code -> proc.halt(code)
  }
}

fn dispatch(args: List(String)) -> Int {
  case args {
    ["new", id, ..title_parts] -> cmd_new(id, string.join(title_parts, " "))
    ["run", ..rest] -> cmd_run_args(rest)
    ["mark", id, key, status_str] -> cmd_mark(id, key, status_str, "")
    ["mark", id, key, status_str, detail] ->
      cmd_mark(id, key, status_str, detail)
    ["watch", ..rest] -> cmd_watch_args(rest)
    ["ls"] -> cmd_ls()
    ["latest"] -> cmd_latest()
    _ -> die("usage: train <new|run|mark|watch|ls|latest> ...")
  }
}

fn cmd_new(id: String, title: String) -> Int {
  let plan_text = case store.stdin_is_tty() {
    True -> ""
    False -> proc.read_stdin()
  }
  case store.create(id, title, plan_text) {
    Error(err) -> die(err)
    Ok(0) -> {
      io.println(
        "created "
        <> id
        <> "; add steps to "
        <> store.train_dir(id)
        <> "/plan (key|label|command)",
      )
      0
    }
    Ok(_) -> 0
  }
}

fn cmd_mark(
  id: String,
  key: String,
  status_str: String,
  detail: String,
) -> Int {
  case store.resolve(Some(id)) {
    Error(err) -> die(err)
    Ok(tid) ->
      case model.parse_status(status_str) {
        Error(Nil) -> die("invalid status: " <> status_str)
        Ok(status) ->
          case store.mark(tid, key, status, detail) {
            Ok(Nil) -> 0
            Error(err) -> die(err)
          }
      }
  }
}

fn cmd_run_args(args: List(String)) -> Int {
  let parallel = list.contains(args, "--parallel")
  let positional = list.filter(args, fn(a) { a != "--parallel" })
  let maybe_id = list.first(positional) |> option.from_result
  case store.resolve(maybe_id) {
    Error(err) -> die(err)
    Ok(id) -> {
      store.install_signal_handler(fn() { mark_live_interrupted(id) })
      store.start_heartbeat(store.train_dir(id))
      case parallel {
        True -> run_parallel(id)
        False -> run_sequential(id)
      }
    }
  }
}

fn mark_live_interrupted(id: String) -> Nil {
  case store.read_state(id) {
    Ok(entries) ->
      list.each(entries, fn(pair) {
        case { pair.1 }.status {
          Live -> {
            let _ = store.mark(id, pair.0, model.Fail, "interrupted")
            Nil
          }
          _ -> Nil
        }
      })
    Error(_) -> Nil
  }
}

fn run_sequential(id: String) -> Int {
  case store.read_steps(id) {
    Error(err) -> die(err)
    Ok(steps) -> run_steps_seq(id, steps, list.length(steps))
  }
}

fn run_steps_seq(id: String, remaining: List(Step), total: Int) -> Int {
  case remaining {
    [] -> store.publish_arrival(id, total)
    [step, ..rest] ->
      case store.read_state(id) {
        Error(err) -> die(err)
        Ok(entries) -> {
          let state_map = dict.from_list(entries)
          case dict.get(state_map, step.key) {
            Error(Nil) ->
              die(
                "step "
                <> step.key
                <> " is in the plan but not in state; was the plan edited?",
              )
            Ok(current) ->
              case model.is_finished(current.status) {
                True -> run_steps_seq(id, rest, total)
                False -> {
                  let _ = store.mark(id, step.key, Live, "")
                  let #(code, raw_tail) = store.run_step(step.command)
                  let detail = model.clean(raw_tail, 200)
                  let status = model.status_for_exit(code)
                  let _ =
                    store.mark(id, step.key, status, case status {
                      Done -> ""
                      _ -> detail
                    })
                  case status {
                    Done -> run_steps_seq(id, rest, total)
                    NeedsUser -> {
                      let suffix = case detail {
                        "" -> ""
                        d -> " (" <> d <> ")"
                      }
                      io.println(
                        "train "
                        <> id
                        <> ": step "
                        <> step.key
                        <> " handed to a human"
                        <> suffix,
                      )
                      model.ex_tempfail
                    }
                    _ -> {
                      io.println_error(
                        "train "
                        <> id
                        <> ": step "
                        <> step.key
                        <> " failed (exit "
                        <> int.to_string(code)
                        <> ")",
                      )
                      code
                    }
                  }
                }
              }
          }
        }
      }
  }
}

fn run_parallel(id: String) -> Int {
  case store.read_steps(id), store.read_state(id) {
    Error(err), _ | _, Error(err) -> die(err)
    Ok(steps), Ok(entries) -> {
      let state_map = dict.from_list(entries)
      case list.find(steps, fn(s) { !dict.has_key(state_map, s.key) }) {
        Ok(missing) ->
          die(
            "step "
            <> missing.key
            <> " is in the plan but not in state; was the plan edited?",
          )
        Error(Nil) -> {
          let pending =
            list.filter(steps, fn(s) {
              let st =
                dict.get(state_map, s.key)
                |> result.map(fn(m) { m.status })
                |> result.unwrap(Pending)
              !model.is_finished(st)
            })
          let codes =
            store.parallel_map(pending, fn(step) {
              let _ = store.mark(id, step.key, Live, "")
              let #(code, raw_tail) = store.run_step(step.command)
              let status = model.status_for_exit(code)
              let detail = case status {
                Done -> ""
                _ -> model.clean(raw_tail, 200)
              }
              let _ = store.mark(id, step.key, status, detail)
              code
            })
          let failed =
            list.find(codes, fn(c) { c != 0 && c != model.ex_tempfail })
          case failed {
            Ok(code) -> {
              io.println_error(
                "train "
                <> id
                <> ": a step failed (exit "
                <> int.to_string(code)
                <> ")",
              )
              code
            }
            Error(Nil) ->
              case list.contains(codes, model.ex_tempfail) {
                True -> {
                  io.println("train " <> id <> ": steps handed to a human")
                  model.ex_tempfail
                }
                False -> store.publish_arrival(id, list.length(steps))
              }
          }
        }
      }
    }
  }
}

fn cmd_watch_args(args: List(String)) -> Int {
  let default_interval =
    envoy.get("TRAIN_WATCH_INTERVAL")
    |> result.try(parse_interval_ms)
    |> result.unwrap(2000)
  case parse_watch_flags(args, None, default_interval, None) {
    Error(err) -> die(err)
    Ok(#(maybe_id, interval_ms, whispers)) ->
      case maybe_id {
        Some(id) ->
          case store.resolve(Some(id)) {
            Error(err) -> die(err)
            Ok(_) -> watch.run(Some(id), interval_ms, whispers)
          }
        None -> watch.run(None, interval_ms, whispers)
      }
  }
}

pub fn parse_watch_flags(
  args: List(String),
  id: Option(String),
  interval_ms: Int,
  whispers: Option(String),
) -> Result(#(Option(String), Int, Option(String)), String) {
  case args {
    [] -> Ok(#(id, interval_ms, whispers))
    ["--interval"] -> Error("--interval requires a numeric value")
    ["--interval", val, ..rest] ->
      case parse_interval_ms(val) {
        Ok(ms) -> parse_watch_flags(rest, id, ms, whispers)
        Error(Nil) -> Error("invalid --interval value: " <> val)
      }
    ["--whispers", next, ..rest] ->
      case string.starts_with(next, "-") {
        True ->
          parse_watch_flags([next, ..rest], id, interval_ms, Some("train"))
        False -> parse_watch_flags(rest, id, interval_ms, Some(next))
      }
    ["--whispers"] -> Ok(#(id, interval_ms, Some("train")))
    [flag, ..] ->
      case string.starts_with(flag, "-") {
        True -> Error("unknown flag: " <> flag)
        False ->
          case args {
            [positional, ..rest] ->
              case id {
                None ->
                  parse_watch_flags(
                    rest,
                    Some(positional),
                    interval_ms,
                    whispers,
                  )
                Some(_) -> Error("unexpected argument: " <> positional)
              }
            [] -> Ok(#(id, interval_ms, whispers))
          }
      }
  }
}

fn parse_interval_ms(raw: String) -> Result(Int, Nil) {
  case float.parse(raw) {
    Ok(f) -> Ok(int.max(100, float.truncate(f *. 1000.0)))
    Error(Nil) ->
      case int.parse(raw) {
        Ok(i) -> Ok(int.max(100, i * 1000))
        Error(Nil) -> Error(Nil)
      }
  }
}

fn cmd_ls() -> Int {
  store.all_trains()
  |> list.each(fn(id) {
    case simplifile.read(store.train_dir(id) <> "/summary") {
      Ok(text) -> proc.write_stdout(text)
      Error(_) -> Nil
    }
  })
  0
}

fn cmd_latest() -> Int {
  case store.resolve(None) {
    Error(err) -> die(err)
    Ok(id) -> {
      io.println(id)
      0
    }
  }
}

fn die(msg: String) -> Int {
  io.println_error("train: " <> msg)
  1
}
