//// The teal-now review pane: keyboard-driven decisions on held plays, every change made by `teal-now review`.

import gleam/list
import gleam/option.{Some}
import teal_review/client
import teal_review/input.{Quit}
import teal_review/queue
import teal_review/render
import teal_review/term

const refresh_ms = 2000

pub fn main() -> Nil {
  term.start()
  loop(0, "")
  term.stop()
}

fn loop(cursor: Int, message: String) -> Nil {
  let all = queue.items(client.read_queue())
  let cursor = input.clamp(cursor, list.length(all))
  term.write(render.frame(all, cursor, message, term.size(), term.local_clock))
  let #(cursor, command) =
    input.on_key(
      cursor,
      input.key_of(term.next_key(refresh_ms)),
      list.length(all),
    )
  case command, queue.selected(all, cursor) {
    Some(Quit), _ -> Nil
    Some(command), Some(item) -> loop(cursor, client.carry_out(command, item))
    _, _ -> loop(cursor, message)
  }
}
