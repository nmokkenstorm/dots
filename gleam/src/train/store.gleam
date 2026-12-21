//// Train filesystem persistence, locking, reeds publishing, and step runner.

import dots/env
import dots/proc
import envoy
import gleam/dict
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import train/model.{
  type Mark, type Status, type Step, type View, Live, Mark, Pending, View,
}

@external(erlang, "train_ffi", "with_lock")
pub fn with_lock(
  dir: String,
  callback: fn() -> Result(a, String),
) -> Result(a, String)

@external(erlang, "train_ffi", "mtime")
pub fn mtime(path: String) -> Result(Int, Nil)

@external(erlang, "train_ffi", "now_sec")
pub fn now_sec() -> Int

@external(erlang, "train_ffi", "stdin_is_tty")
pub fn stdin_is_tty() -> Bool

@external(erlang, "train_ffi", "install_signal_handler")
pub fn install_signal_handler(on_interrupt: fn() -> Nil) -> Nil

@external(erlang, "train_ffi", "run_step")
pub fn run_step(command: String) -> #(Int, String)

@external(erlang, "train_ffi", "start_heartbeat")
pub fn start_heartbeat(dir: String) -> Nil

@external(erlang, "train_ffi", "parallel_map")
pub fn parallel_map(items: List(a), fun: fn(a) -> b) -> List(b)

@external(erlang, "train_ffi", "reeds_pub")
fn raw_reeds_pub(
  topic: String,
  body: String,
  kind: String,
  sender: String,
) -> Nil

pub fn root_dir() -> String {
  env.state_dir("TRAIN_ROOT", "train")
}

pub fn train_dir(id: String) -> String {
  root_dir() <> "/" <> id
}

pub fn all_trains() -> List(String) {
  let root = root_dir()
  case simplifile.read_directory(root) {
    Error(_) -> []
    Ok(names) ->
      names
      |> list.filter(fn(name) {
        case simplifile.is_directory(root <> "/" <> name) {
          Ok(True) -> True
          _ -> False
        }
      })
      |> list.map(fn(name) {
        let t = mtime(root <> "/" <> name) |> result.unwrap(0)
        #(name, t)
      })
      |> list.sort(fn(a, b) { int.compare(b.1, a.1) })
      |> list.map(fn(pair) { pair.0 })
  }
}

pub fn resolve(maybe_id: Option(String)) -> Result(String, String) {
  case maybe_id {
    None ->
      case list.first(all_trains()) {
        Ok(id) -> Ok(id)
        Error(Nil) -> Error("no trains yet")
      }
    Some(id) ->
      case simplifile.is_directory(train_dir(id)) {
        Ok(True) -> Ok(id)
        _ -> Error("unknown train: " <> id)
      }
  }
}

pub fn create(
  id: String,
  title: String,
  plan_text: String,
) -> Result(Int, String) {
  case model.valid_id(id) {
    False -> Error("id must be kebab-case (it becomes a reeds topic segment)")
    True -> {
      let dir = train_dir(id)
      case simplifile.is_file(dir <> "/plan") {
        Ok(True) -> Error("train " <> id <> " already exists")
        _ -> {
          use steps <- result.try(model.parse_plan(plan_text, "<stdin>"))
          use _ <- result.try(
            simplifile.create_directory_all(dir)
            |> result.map_error(fn(e) {
              "could not create train dir: " <> simplifile.describe_error(e)
            }),
          )
          let header = case string.trim(title) {
            "" -> id
            t -> t
          }
          use _ <- result.try(proc.atomic_write(dir <> "/title", header <> "\n"))
          use _ <- result.try(proc.atomic_write(dir <> "/plan", plan_text))
          let entries = list.map(steps, fn(s) { #(s.key, Mark(Pending, "")) })
          use _ <- result.try(proc.atomic_write(
            dir <> "/state",
            model.render_state(entries),
          ))
          use _ <- result.try(proc.atomic_write(
            dir <> "/summary",
            model.format_summary(id, steps, entries) <> "\n",
          ))
          Ok(list.length(steps))
        }
      }
    }
  }
}

pub fn read_steps(id: String) -> Result(List(Step), String) {
  let path = train_dir(id) <> "/plan"
  case simplifile.read(path) {
    Ok(text) -> model.parse_plan(text, path)
    Error(_) -> Error("could not read plan for " <> id)
  }
}

pub fn read_state(id: String) -> Result(List(#(String, Mark)), String) {
  let path = train_dir(id) <> "/state"
  case simplifile.read(path) {
    Ok(text) -> model.parse_state(text, path)
    Error(_) -> Error("could not read state for " <> id)
  }
}

pub fn read_title(id: String) -> String {
  simplifile.read(train_dir(id) <> "/title")
  |> result.unwrap(id)
  |> string.trim
}

pub fn mark(
  id: String,
  key: String,
  status: Status,
  detail: String,
) -> Result(Nil, String) {
  let dir = train_dir(id)
  let cleaned = model.clean(detail, 200)
  let outcome =
    with_lock(dir, fn() {
      use entries <- result.try(read_state(id))
      use steps <- result.try(read_steps(id))
      let exists = list.any(entries, fn(pair) { pair.0 == key })
      case exists {
        False -> Error("unknown step: " <> key)
        True -> {
          let next_mark = Mark(status, cleaned)
          let updated =
            list.map(entries, fn(pair) {
              case pair.0 == key {
                True -> #(key, next_mark)
                False -> pair
              }
            })
          use _ <- result.try(proc.atomic_write(
            dir <> "/state",
            model.render_state(updated),
          ))
          use _ <- result.try(proc.atomic_write(
            dir <> "/summary",
            model.format_summary(id, steps, updated) <> "\n",
          ))
          let label =
            list.find(steps, fn(s) { s.key == key })
            |> result.map(fn(s) { s.label })
            |> result.unwrap("")
          Ok(#(next_mark, label))
        }
      }
    })
  case outcome {
    Error(err) -> Error(err)
    Ok(#(next_mark, label)) -> {
      whisper_step(id, key, label, next_mark)
      Ok(Nil)
    }
  }
}

pub fn load_view(id: String) -> Option(View) {
  let dir = train_dir(id)
  case read_steps(id), read_state(id) {
    Ok(steps), Ok(entries) -> {
      let state_map = dict.from_list(entries)
      let marks =
        list.map(steps, fn(s) {
          dict.get(state_map, s.key) |> result.unwrap(Mark(Pending, ""))
        })
      let now = now_sec()
      let hb_age = case mtime(dir <> "/heartbeat") {
        Ok(t) -> Some(int.max(0, now - t))
        Error(Nil) -> None
      }
      let runner_gone = case hb_age {
        Some(age) if age > model.heartbeat_fresh_secs ->
          list.any(marks, fn(m) { m.status == Live })
        _ -> False
      }
      let dir_mt = mtime(dir) |> result.unwrap(now)
      Some(View(
        id: id,
        title: read_title(id),
        steps: steps,
        marks: marks,
        runner_gone: runner_gone,
        dir_mtime: dir_mt,
        heartbeat_age: hb_age,
      ))
    }
    _, _ -> None
  }
}

pub fn publish_arrival(id: String, step_count: Int) -> Int {
  let body =
    json.object([
      #("title", json.string(read_title(id))),
      #("steps", json.int(step_count)),
    ])
    |> json.to_string
  publish("train." <> id, body, "done")
  io.println("train " <> id <> ": all steps done, party over")
  0
}

fn whisper_step(id: String, key: String, label: String, m: Mark) -> Nil {
  let fields = [
    #("status", json.string(model.status_to_string(m.status))),
    #("label", json.string(label)),
  ]
  let fields = case m.detail {
    "" -> fields
    d -> list.append(fields, [#("detail", json.string(d))])
  }
  let body = json.object(fields) |> json.to_string
  publish("train." <> id <> "." <> key, body, model.reeds_kind(m.status))
}

fn publish(topic: String, body: String, kind: String) -> Nil {
  case envoy.get("TRAIN_NO_REEDS") {
    Ok(v) if v != "" -> Nil
    _ -> {
      let sender = envoy.get("REEDS_SENDER") |> result.unwrap("train")
      raw_reeds_pub(topic, body, kind, sender)
    }
  }
}
