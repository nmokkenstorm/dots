//// WebSocket frames: masked on the way out, never masked on the way in.

import gleam/bit_array
import gleam/int

pub const max_payload = 4_194_304

pub type Frame {
  Frame(final: Bool, opcode: Int, payload: BitArray)
}

pub type Decoded {
  Complete(frame: Frame, rest: BitArray)
  Partial
  Invalid(reason: String)
}

pub fn encode(opcode: Int, payload: BitArray, mask: BitArray) -> BitArray {
  let size = bit_array.byte_size(payload)
  let length = case size {
    _ if size < 126 -> <<1:1, size:7>>
    _ if size < 65_536 -> <<1:1, 126:7, size:16>>
    _ -> <<1:1, 127:7, size:64>>
  }
  <<
    1:1,
    0:3,
    opcode:4,
    length:bits,
    mask:bits,
    xor(payload, mask, mask, <<>>):bits,
  >>
}

fn xor(
  payload: BitArray,
  mask: BitArray,
  cycle: BitArray,
  acc: BitArray,
) -> BitArray {
  case payload, cycle {
    <<byte, rest:bytes>>, <<key, keys:bytes>> ->
      xor(rest, mask, keys, <<acc:bits, int.bitwise_exclusive_or(byte, key)>>)
    <<_, _:bytes>>, _ -> xor(payload, mask, mask, acc)
    _, _ -> acc
  }
}

pub fn decode(buffer: BitArray) -> Decoded {
  case buffer {
    <<_:8, 1:1, _:bits>> -> Invalid("masked server frame")
    <<fin:1, _:3, opcode:4, 0:1, 127:7, size:64, rest:bytes>> ->
      take(fin, opcode, size, rest)
    <<fin:1, _:3, opcode:4, 0:1, 126:7, size:16, rest:bytes>> ->
      take(fin, opcode, size, rest)
    <<fin:1, _:3, opcode:4, 0:1, size:7, rest:bytes>> if size < 126 ->
      take(fin, opcode, size, rest)
    _ -> Partial
  }
}

fn take(fin: Int, opcode: Int, size: Int, rest: BitArray) -> Decoded {
  case size > max_payload, rest {
    True, _ -> Invalid("oversized frame")
    False, <<payload:bytes-size(size), after:bytes>> ->
      Complete(Frame(fin == 1, opcode, payload), after)
    False, _ -> Partial
  }
}
