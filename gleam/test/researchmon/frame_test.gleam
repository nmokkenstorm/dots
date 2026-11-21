import gleam/bit_array
import gleam/list
import researchmon/frame.{Complete, Frame, Invalid, Partial}

pub fn encode_masks_the_payload_test() {
  assert frame.encode(1, <<"Hi":utf8>>, <<1, 2, 3, 4>>)
    == <<129, 130, 1, 2, 3, 4, 73, 107>>
}

pub fn encode_uses_extended_lengths_test() {
  let cases = [#(125, 2), #(126, 4), #(65_535, 4), #(65_536, 10)]
  list.each(cases, fn(case_) {
    let #(size, header) = case_
    let encoded = frame.encode(2, <<0:size(size)-unit(8)>>, <<0, 0, 0, 0>>)
    assert bit_array.byte_size(encoded) == header + 4 + size
  })
}

pub fn decode_test() {
  let cases = [
    #(<<129, 2, "hi":utf8, 7>>, Complete(Frame(True, 1, <<"hi":utf8>>), <<7>>)),
    #(<<1, 2, "hi":utf8>>, Complete(Frame(False, 1, <<"hi":utf8>>), <<>>)),
    #(<<137, 0>>, Complete(Frame(True, 9, <<>>), <<>>)),
    #(<<130, 126, 0, 3, 1, 2, 3>>, Complete(Frame(True, 2, <<1, 2, 3>>), <<>>)),
    #(<<129, 5, "hi":utf8>>, Partial),
    #(<<129>>, Partial),
    #(<<>>, Partial),
    #(<<129, 130, 1, 2, 3, 4>>, Invalid("masked server frame")),
    #(<<129, 127, 0, 0, 0, 0, 1, 0, 0, 1>>, Invalid("oversized frame")),
  ]
  list.each(cases, fn(case_) {
    let #(bytes, expected) = case_
    assert frame.decode(bytes) == expected
  })
}
