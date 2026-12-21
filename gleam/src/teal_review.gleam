//// The teal-now review pane & CLI: keyboard-driven decisions, list/approve/reject, and thumbnail prefetch.

import argv
import atproto_core/did
import atproto_core/oauth/session
import dots/ansi
import dots/atproto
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

pub const oauth_scope =
  "atproto repo:fm.teal.feed.play?action=create&action=update repo:fm.teal.actor.status"

pub fn main() -> Nil {
  case argv.load().arguments {
    ["login"] -> {
      io.println_error("usage: teal login <handle>")
      proc.halt(1)
    }
    ["login", handle] -> run_login(handle)
    ["publish", "create", collection] -> run_publish_create(collection)
    ["publish", "put", collection, rkey] -> run_publish_put(collection, rkey)
    ["publish", "delete", collection, rkey] ->
      run_publish_delete(collection, rkey)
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
    [] -> run_tui()
    other -> {
      io.println_error(
        "teal: unknown review arguments: " <> string.join(other, " "),
      )
      proc.halt(1)
    }
  }
}

fn run_login(handle: String) -> Nil {
  io.println("starting ATProto OAuth login for " <> handle <> "...")
  let open = fn(url) {
    io.println("authorize in your browser:\n" <> url)
    case store.open_url(url) {
      Ok(_) -> Ok(Nil)
      Error(err) -> {
        io.println_error(
          "could not launch browser ("
          <> err
          <> "); open the URL above manually",
        )
        Ok(Nil)
      }
    }
  }
  case atproto.login(handle, oauth_scope, open) {
    Error(err) -> {
      io.println_error("teal-review login failed: " <> err)
      proc.halt(1)
    }
    Ok(stored) -> {
      let path = store.oauth_session_path()
      case atproto.save_session(path, stored) {
        Error(err) -> {
          io.println_error("failed to save session: " <> err)
          proc.halt(1)
        }
        Ok(Nil) ->
          io.println(
            "logged in as "
            <> did.to_string(session.did(stored.session))
            <> " (saved to "
            <> path
            <> ")",
          )
      }
    }
  }
}

fn run_publish_create(collection: String) -> Nil {
  let body = proc.read_stdin()
  finish_publish(atproto.create_record(
    store.oauth_session_path(),
    collection,
    body,
  ))
}

fn run_publish_put(collection: String, rkey: String) -> Nil {
  let body = proc.read_stdin()
  finish_publish(atproto.put_record(
    store.oauth_session_path(),
    collection,
    rkey,
    body,
  ))
}

fn run_publish_delete(collection: String, rkey: String) -> Nil {
  finish_publish(atproto.delete_record(
    store.oauth_session_path(),
    collection,
    rkey,
  ))
}

fn finish_publish(outcome: Result(String, String)) -> Nil {
  case outcome {
    Ok(resp) -> proc.write_stdout(resp <> "\n")
    Error(err) -> {
      io.println_error("teal: " <> err)
      proc.halt(1)
    }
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
          let dir = client.state_dir()
          let outcome =
            store.carry_out(
              dir,
              plan,
              store.publish_play,
              store.remember_artists,
            )
          case string.contains(outcome, "failed") {
            True -> {
              io.println_error("teal: " <> outcome)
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
          io.println_error("teal: no held play at index " <> index_str)
          proc.halt(1)
        }
      }
    _ -> {
      io.println_error("teal: invalid index " <> index_str)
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
