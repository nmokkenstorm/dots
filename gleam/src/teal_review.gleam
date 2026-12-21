//// The teal-now review pane: keyboard-driven decisions on held plays, plus preemptive thumbnail prefetch.

import argv
import dots/ansi
import gleam/io
import gleam/list
import gleam/option.{Some}
import teal_review/art.{type ImageMode, Search, VideoId}
import teal_review/client
import teal_review/input.{Quit}
import teal_review/prefetch
import teal_review/queue
import teal_review/render
import teal_review/term

const refresh_ms = 2000

pub fn main() -> Nil {
  case argv.load().arguments {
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
