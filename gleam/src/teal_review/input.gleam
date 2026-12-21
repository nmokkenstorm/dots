//// Keyboard tokens, cursor clamping, and review commands.

import gleam/int
import gleam/option.{type Option, None, Some}

pub type Key {
  Press(String)
  Up
  Down
  Escape
  Other
}

pub type Decision {
  Approve(remember: Bool)
  Reject(remember: Bool)
}

pub type Command {
  Decide(Decision)
  Open
  Quit
}

/// Parse the terminal layer's key token ("up", "down", "esc", "refresh", one char, or "").
pub fn key_of(token: String) -> Key {
  case token {
    "up" -> Up
    "down" -> Down
    "esc" -> Escape
    "" | "refresh" -> Other
    char -> Press(char)
  }
}

pub fn clamp(cursor: Int, count: Int) -> Int {
  int.max(0, int.min(cursor, count - 1))
}

/// Apply a key to the cursor, returning the new cursor and at most one command.
pub fn on_key(cursor: Int, key: Key, count: Int) -> #(Int, Option(Command)) {
  case key {
    Press("j") | Down -> #(clamp(cursor + 1, count), None)
    Press("k") | Up -> #(clamp(cursor - 1, count), None)
    Press("a") -> #(cursor, Some(Decide(Approve(False))))
    Press("A") -> #(cursor, Some(Decide(Approve(True))))
    Press("r") -> #(cursor, Some(Decide(Reject(False))))
    Press("R") -> #(cursor, Some(Decide(Reject(True))))
    Press("o") -> #(cursor, Some(Open))
    Press("q") | Press("\u{03}") | Escape -> #(cursor, Some(Quit))
    _ -> #(cursor, None)
  }
}
