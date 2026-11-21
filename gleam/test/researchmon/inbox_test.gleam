import gleam/bit_array
import researchmon/inbox.{Closed, Ping, Problem, Text}

pub fn fragments_pings_and_split_reads_test() {
  let stream = <<
    1,
    3,
    "{\"a":utf8,
    137,
    4,
    "ping":utf8,
    0,
    3,
    "\":1":utf8,
    128,
    1,
    "}":utf8,
  >>
  let #(first, events) = inbox.feed(inbox.new(), bit_array_slice(stream, 0, 7))
  assert events == []
  let #(_, events) =
    inbox.feed(
      first,
      bit_array_slice(stream, 7, bit_array.byte_size(stream) - 7),
    )
  assert events == [Ping(<<"ping":utf8>>), Text("{\"a\":1}")]
}

pub fn a_final_continuation_completes_the_message_test() {
  let #(_, events) =
    inbox.feed(inbox.new(), <<1, 3, "{\"a":utf8, 137, 0, 128, 4, "\":1}":utf8>>)
  assert events == [Ping(<<>>), Text("{\"a\":1}")]
}

pub fn pongs_are_ignored_and_close_ends_test() {
  let #(_, events) =
    inbox.feed(inbox.new(), <<
      138,
      0,
      129,
      2,
      "{}":utf8,
      136,
      0,
      129,
      2,
      "{}":utf8,
    >>)
  assert events == [Text("{}"), Closed]
}

pub fn protocol_errors_test() {
  let #(_, events) = inbox.feed(inbox.new(), <<131, 0>>)
  assert events == [Problem("unexpected frame")]
  let #(_, events) = inbox.feed(inbox.new(), <<129, 130, 1, 2, 3, 4>>)
  assert events == [Problem("masked server frame")]
}

fn bit_array_slice(bits, from, length) {
  let assert Ok(part) = bit_array.slice(bits, from, length)
  part
}
