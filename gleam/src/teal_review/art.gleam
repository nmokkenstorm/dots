//// YouTube thumbnail IDs, image protocol detection, Kitty graphics, and truecolor half-block art.

import gleam/bit_array
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import teal_review/term.{type ColorMode, NoColor, TrueColor}

pub const thumb_cols = 20

pub const thumb_rows = 5

pub type ImageMode {
  Kitty(in_tmux: Bool)
  HalfBlock
  NoArt
}

pub type Art {
  HalfBlockArt(lines: List(String))
  KittyArt(png_b64: String, in_tmux: Bool)
}

pub type ThumbSource {
  VideoId(id: String)
  Search(cache_key: String, query: String)
}

/// Deterministic 16-char hex cache key for a search query.
pub fn query_key(query: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(query))
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(0, 16)
}

/// Choose the best supported image mode for the current terminal.
pub fn detect_mode(
  color_mode: ColorMode,
  kitty_capable: Bool,
  in_tmux: Bool,
  tmux_passthrough: Bool,
) -> ImageMode {
  case color_mode {
    NoColor -> NoArt
    TrueColor ->
      case kitty_capable && { !in_tmux || tmux_passthrough } {
        True -> Kitty(in_tmux)
        False -> HalfBlock
      }
  }
}

/// Extract an 11-character YouTube video ID from watch or short URLs.
pub fn youtube_id(url: String) -> Option(String) {
  let candidate = case string.split_once(url, "youtu.be/") {
    Ok(#(_, rest)) -> take_until(rest, ["?", "&", "#", "/"])
    Error(Nil) ->
      case
        string.contains(url, "youtube.com/")
        || string.contains(url, "youtube-nocookie.com/")
      {
        True -> query_param(url, "v")
        False -> ""
      }
  }
  case is_valid_id(candidate) {
    True -> Some(candidate)
    False -> None
  }
}

fn query_param(url: String, key: String) -> String {
  case string.split_once(url, "?") {
    Error(Nil) -> ""
    Ok(#(_, query)) -> {
      let clean = take_until(query, ["#"])
      clean
      |> string.split("&")
      |> list.find_map(fn(pair) {
        case string.split_once(pair, "=") {
          Ok(#(k, v)) if k == key -> Ok(v)
          _ -> Error(Nil)
        }
      })
      |> result.unwrap("")
    }
  }
}

fn take_until(text: String, stops: List(String)) -> String {
  list.fold(stops, text, fn(acc, stop) {
    case string.split_once(acc, stop) {
      Ok(#(head, _)) -> head
      Error(Nil) -> acc
    }
  })
}

fn is_valid_id(id: String) -> Bool {
  string.length(id) == 11 && list.all(string.to_graphemes(id), is_id_char)
}

fn is_id_char(ch: String) -> Bool {
  string.contains(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-",
    ch,
  )
}

/// Turn raw rgb24 bytes (cols * rows * 2 pixels) into `rows` lines of truecolor `▀` half-blocks.
pub fn half_blocks(
  rgb: BitArray,
  cols: Int,
  rows: Int,
) -> Option(List(String)) {
  let expected = cols * rows * 2 * 3
  case bit_array.byte_size(rgb) == expected && cols > 0 && rows > 0 {
    False -> None
    True -> {
      let row_bytes = cols * 3
      let lines =
        indices(0, rows)
        |> list.map(fn(r) {
          let top_offset = r * 2 * row_bytes
          let bot_offset = { r * 2 + 1 } * row_bytes
          render_block_row(rgb, top_offset, bot_offset, cols)
        })
      Some(lines)
    }
  }
}

fn render_block_row(
  rgb: BitArray,
  top_offset: Int,
  bot_offset: Int,
  cols: Int,
) -> String {
  let cells =
    indices(0, cols)
    |> list.map(fn(c) {
      let #(r1, g1, b1) = pixel_at(rgb, top_offset + c * 3)
      let #(r2, g2, b2) = pixel_at(rgb, bot_offset + c * 3)
      "\u{1b}[38;2;"
      <> int.to_string(r1)
      <> ";"
      <> int.to_string(g1)
      <> ";"
      <> int.to_string(b1)
      <> ";48;2;"
      <> int.to_string(r2)
      <> ";"
      <> int.to_string(g2)
      <> ";"
      <> int.to_string(b2)
      <> "m▀"
    })
  string.concat(cells) <> "\u{1b}[0m"
}

fn indices(from: Int, to: Int) -> List(Int) {
  indices_acc(from, to, []) |> list.reverse
}

fn indices_acc(from: Int, to: Int, acc: List(Int)) -> List(Int) {
  case from < to {
    True -> indices_acc(from + 1, to, [from, ..acc])
    False -> acc
  }
}

fn pixel_at(rgb: BitArray, offset: Int) -> #(Int, Int, Int) {
  case bit_array.slice(rgb, offset, 3) {
    Ok(<<r:8, g:8, b:8>>) -> #(r, g, b)
    _ -> #(0, 0, 0)
  }
}

/// Clear any active Kitty graphics placements (wrapped for tmux passthrough when needed).
pub fn kitty_clear(in_tmux: Bool) -> String {
  wrap_kitty("\u{1b}_Ga=d,d=A,q=2\u{1b}\\", in_tmux)
}

/// Transmit a base64 PNG via Kitty graphics protocol at the current cursor position.
pub fn kitty_transmit(
  png_b64: String,
  cols: Int,
  rows: Int,
  in_tmux: Bool,
) -> String {
  let chunks = split_chunks(png_b64, 4096)
  let total = list.length(chunks)
  chunks
  |> list.index_map(fn(chunk, idx) {
    let more = case idx + 1 < total {
      True -> "1"
      False -> "0"
    }
    let payload = case idx {
      0 ->
        "\u{1b}_Ga=T,f=100,q=2,c="
        <> int.to_string(cols)
        <> ",r="
        <> int.to_string(rows)
        <> ",m="
        <> more
        <> ";"
        <> chunk
        <> "\u{1b}\\"
      _ -> "\u{1b}_Gm=" <> more <> ";" <> chunk <> "\u{1b}\\"
    }
    wrap_kitty(payload, in_tmux)
  })
  |> string.concat
}

fn wrap_kitty(seq: String, in_tmux: Bool) -> String {
  case in_tmux {
    False -> seq
    True ->
      "\u{1b}Ptmux;"
      <> string.replace(seq, "\u{1b}", "\u{1b}\u{1b}")
      <> "\u{1b}\\"
  }
}

fn split_chunks(text: String, chunk_size: Int) -> List(String) {
  split_chunks_acc(bit_array.from_string(text), chunk_size, []) |> list.reverse
}

fn split_chunks_acc(
  bytes: BitArray,
  chunk_size: Int,
  acc: List(String),
) -> List(String) {
  let size = bit_array.byte_size(bytes)
  case size <= chunk_size {
    True -> [bit_array.to_string(bytes) |> result.unwrap(""), ..acc]
    False -> {
      let head =
        bit_array.slice(bytes, 0, chunk_size)
        |> result.try(bit_array.to_string)
        |> result.unwrap("")
      let tail =
        bit_array.slice(bytes, chunk_size, size - chunk_size)
        |> result.unwrap(<<>>)
      split_chunks_acc(tail, chunk_size, [head, ..acc])
    }
  }
}
