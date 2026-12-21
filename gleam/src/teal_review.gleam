//// The teal-now review pane & CLI: keyboard-driven decisions, list/approve/reject, and thumbnail prefetch.

import argv
import dots/ansi
import dots/proc
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{Some}
import gleam/string
import teal_review/art.{type ImageMode, Search, VideoId}
import teal_review/client
import teal_review/input.{Quit}
import teal_review/prefetch
import teal_review/queue
import teal_review/render
import teal_review/store
import teal_review/term

const refresh_ms = 2000

pub fn main() -> Nil {
  case argv.load().arguments {
    ["list"] -> run_list()
    ["open", url] -> {
      let _ = store.open_url(url)
      Nil
    }
    ["approve", index_str, ..flags] ->
      run_cli_decide(index_str, True, list.contains(flags, "--allow"))
    ["reject", index_str, ..flags] ->
      run_cli_decide(index_str, False, list.contains(flags, "--deny"))
    ["prefetch"] -> run_prefetch(client.read_queue(), True)
    ["prefetch-last"] -> {
      let rows = case list.last(client.read_queue()) {
        Ok(last) -> [last]
        Error(Nil) -> []
      }
      run_prefetch(rows, False)
    }
    _ -> run_tui()
  }
}

fn run_list() -> Nil {
  let held = client.read_queue()
  list.index_map(held, fn(r, idx) {
    let n = string.pad_start(int.to_string(idx + 1), 3, " ")
    let artists = string.join(r.artists, ", ")
    n
    <> "  "
    <> r.track
    <> "  ·  "
    <> artists
    <> "  ("
    <> r.reason
    <> ", "
    <> r.played_time
    <> ")"
  })
  |> list.each(fn(line) { proc.write_stdout(line <> "\n") })
  case held {
    [] -> io.println("nothing held")
    _ -> io.println(int.to_string(list.length(held)) <> " held")
  }
}

fn run_cli_decide(index_str: String, approve: Bool, remember: Bool) -> Nil {
  let held = client.read_queue()
  case int.parse(index_str) {
    Ok(n) if n >= 1 ->
      case list.drop(held, n - 1) |> list.first {
        Ok(target) -> {
          let plan = store.decide([target], approve, remember)
          let outcome =
            store.carry_out(
              client.state_dir(),
              plan,
              store.publish_via_goat,
              store.remember_artists,
            )
          case string.contains(outcome, "failed") {
            True -> {
              io.println_error("teal-now: publish failed for " <> target.track)
              proc.halt(1)
            }
            False -> {
              let verb = case approve {
                True -> "approved"
                False -> "rejected"
              }
              proc.write_stdout(verb <> ": " <> target.track <> "\n")
            }
          }
        }
        Error(Nil) -> {
          io.println_error("teal-now: no held play at index " <> index_str)
          proc.halt(1)
        }
      }
    _ -> {
      io.println_error("teal-now: invalid index " <> index_str)
      proc.halt(1)
    }
  }
}

fn run_prefetch(rows, verbose: Bool) -> Nil {
  let dir = client.state_dir() <> "/thumbs"
  let fetch = fn(source) {
    let #(cache_key, video_id, query) = case source {
      VideoId(id) -> #(id, id, "")
      Search(key, q) -> #(key, "", q)
    }
    term.fetch_thumb_sync(
      cache_key,
      video_id,
      query,
      dir,
      art.thumb_cols,
      art.thumb_rows,
    )
  }
  let summary = prefetch.run(rows, fetch, client.attach_origin)
  case verbose {
    True -> io.println(prefetch.format_summary(summary))
    False -> Nil
  }
}

fn run_tui() -> Nil {
  let color = ansi.color_mode()
  let img_mode = client.image_mode(color)
  term.with_raw(fn() { loop(0, "", color, img_mode, "") })
}

fn loop(
  cursor: Int,
  message: String,
  color: ansi.ColorMode,
  img_mode: ImageMode,
  last_frame: String,
) -> Nil {
  let all = queue.items(client.read_queue())
  let cursor = input.clamp(cursor, list.length(all))
  let selected = queue.selected(all, cursor)
  let thumb = client.load_art(selected, img_mode)
  let next_frame =
    render.frame(
      all,
      cursor,
      message,
      term.size(),
      term.now_local(),
      term.local_stamp,
      color,
      img_mode,
      thumb,
    )
  case next_frame == last_frame {
    True -> Nil
    False -> term.write(next_frame)
  }
  let #(cursor, command) =
    input.on_key(
      cursor,
      input.key_of(term.next_key(refresh_ms)),
      list.length(all),
    )
  case command, queue.selected(all, cursor) {
    Some(Quit), _ -> Nil
    Some(command), Some(item) ->
      loop(cursor, client.carry_out(command, item), color, img_mode, next_frame)
    _, _ -> loop(cursor, message, color, img_mode, next_frame)
  }
}
