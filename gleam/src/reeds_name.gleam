//// reeds-name: deterministic human-readable agent name from an arbitrary id.

import argv
import dots/proc
import gleam/crypto
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import simplifile

const propernames_path = "/usr/share/dict/propernames"

const adjectives = [
  "amber", "brisk", "calm", "clever", "copper", "crisp", "dapper", "eager",
  "fleet", "gentle", "glad", "golden", "hardy", "keen", "lucid", "mellow",
  "merry", "nimble", "noble", "patient", "polite", "prompt", "quiet", "rapid",
  "ruddy", "sage", "sharp", "silent", "sleek", "solid", "spry", "stark",
  "steady", "stout", "sunny", "swift", "tidy", "trusty", "vivid", "warm", "wise",
  "witty", "zesty", "bold", "brave", "bright", "candid", "civil", "frank",
  "plucky",
]

pub fn main() -> Nil {
  case argv.load().arguments {
    [id, ..] if id != "" -> io.println(name_for(id))
    _ -> {
      io.println_error("usage: reeds-name <id>")
      proc.halt(1)
    }
  }
}

pub fn name_for(id: String) -> String {
  let names = case simplifile.read(propernames_path) {
    Ok(raw) ->
      raw
      |> string.split("\n")
      |> list.map(string.trim)
      |> list.filter(fn(line) { line != "" })
    Error(_) -> []
  }
  name_from_list(id, names)
}

pub fn name_from_list(id: String, names: List(String)) -> String {
  let adj = pick_at(adjectives, hash_u32(id)) |> result_or("quiet")
  let seed_hash = hash_u32("seed:" <> id)
  let noun = case names {
    [] -> int.to_string(seed_hash % 1000)
    _ -> {
      let picked = pick_at(names, seed_hash) |> result_or("")
      let clean = sanitize_segment(picked, 48)
      case clean {
        "" -> int.to_string(seed_hash % 1000)
        valid -> valid
      }
    }
  }
  adj <> "-" <> noun
}

pub fn sanitize_segment(raw: String, max_len: Int) -> String {
  raw
  |> string.lowercase
  |> string.to_graphemes
  |> list.filter(fn(ch) {
    string.contains("abcdefghijklmnopqrstuvwxyz0123456789_-", ch)
  })
  |> list.take(max_len)
  |> string.concat
}

fn hash_u32(text: String) -> Int {
  case crypto.hash(crypto.Sha256, <<text:utf8>>) {
    <<n:32-unsigned-int, _:bits>> -> n
    _ -> 0
  }
}

fn pick_at(items: List(a), index_seed: Int) -> Result(a, Nil) {
  let count = list.length(items)
  case count {
    0 -> Error(Nil)
    _ -> list_nth(items, index_seed % count)
  }
}

fn list_nth(items: List(a), index: Int) -> Result(a, Nil) {
  case items, index {
    [], _ -> Error(Nil)
    [head, ..], 0 -> Ok(head)
    [_, ..rest], n if n > 0 -> list_nth(rest, n - 1)
    _, _ -> Error(Nil)
  }
}

fn result_or(res: Result(a, Nil), fallback: a) -> a {
  case res {
    Ok(v) -> v
    Error(Nil) -> fallback
  }
}
