import gleam/option.{None, Some}
import gleam/string
import teal_review/art.{HalfBlock, Kitty, NoArt}
import teal_review/term.{NoColor, TrueColor}

pub fn youtube_id_test() {
  assert art.youtube_id("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42")
    == Some("dQw4w9WgXcQ")
  assert art.youtube_id("https://music.youtube.com/watch?v=abc123_-XYZ")
    == Some("abc123_-XYZ")
  assert art.youtube_id("https://youtu.be/dQw4w9WgXcQ?t=10")
    == Some("dQw4w9WgXcQ")
  assert art.youtube_id("https://www.youtube.com/watch?v=short") == None
  assert art.youtube_id("https://soundcloud.com/artist/track") == None
}

pub fn detect_mode_test() {
  assert art.detect_mode(NoColor, True, False, False) == NoArt
  assert art.detect_mode(TrueColor, False, False, False) == HalfBlock
  assert art.detect_mode(TrueColor, True, False, False) == Kitty(False)
  assert art.detect_mode(TrueColor, True, True, False) == HalfBlock
  assert art.detect_mode(TrueColor, True, True, True) == Kitty(True)
}

pub fn half_blocks_test() {
  // 2 cols x 1 row = 2x2 pixels = 12 bytes
  let rgb = <<255, 0, 0, 0, 255, 0, 0, 0, 255, 10, 20, 30>>
  let assert Some([line]) = art.half_blocks(rgb, 2, 1)
  assert string.contains(line, "\u{1b}[38;2;255;0;0;48;2;0;0;255m▀")
  assert string.contains(line, "\u{1b}[38;2;0;255;0;48;2;10;20;30m▀")
  assert art.half_blocks(<<1, 2, 3>>, 2, 1) == None
}

pub fn kitty_escape_wrapping_test() {
  let direct = art.kitty_transmit("AAAA", 20, 5, False)
  assert string.starts_with(direct, "\u{1b}_Ga=T,f=100,q=2,c=20,r=5,m=0;AAAA")
  let wrapped = art.kitty_transmit("AAAA", 20, 5, True)
  assert string.starts_with(wrapped, "\u{1b}Ptmux;\u{1b}\u{1b}_Ga=T")
  assert string.ends_with(wrapped, "\u{1b}\\")
}

pub fn query_key_is_stable_and_short_test() {
  let key = art.query_key("Andromedik Tomorrowland 2026")
  assert string.length(key) == 16
  assert key == art.query_key("Andromedik Tomorrowland 2026")
  assert key != art.query_key("Other Track")
}
