//// A JSON-RPC session with the Codex app-server over its unix-socket WebSocket.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/result
import researchmon/frame
import researchmon/handshake.{Accepted, NeedMore, Rejected}
import researchmon/inbox.{type Event, type Inbox, Closed, Ping, Problem, Text}
import researchmon/rpc.{Answer, Failed, Malformed, NotOurs}
import researchmon/socket.{type Socket}

pub opaque type Connection {
  Connection(
    socket: Socket,
    inbox: Inbox,
    queue: List(Event),
    sequence: Int,
    deadline: Int,
  )
}

pub type Disconnected {
  Disconnected(reason: String)
}

/// Every read and write shares one deadline, so a wedged server costs at most that long.
pub fn connect(
  path: String,
  deadline: Int,
) -> Result(Connection, Disconnected) {
  use socket <- result.try(
    socket.connect(path, remaining(deadline)) |> result.map_error(Disconnected),
  )
  let key = bit_array.base64_encode(crypto.strong_random_bytes(16), True)
  let opened = {
    use _ <- result.try(
      socket.send(socket, handshake.request(key))
      |> result.map_error(Disconnected),
    )
    await_upgrade(socket, key, <<>>, deadline)
  }
  case opened {
    Ok(rest) -> {
      let #(inbox, events) = inbox.feed(inbox.new(), rest)
      Ok(Connection(socket, inbox, events, 0, deadline))
    }
    Error(error) -> {
      socket.close(socket)
      Error(error)
    }
  }
}

pub fn close(connection: Connection) -> Nil {
  socket.close(connection.socket)
}

pub fn notify(
  connection: Connection,
  method: String,
) -> Result(Connection, Disconnected) {
  send_text(connection, rpc.notification(method)) |> result.replace(connection)
}

/// The inner result is the server refusing this one request; the outer one is the session being gone.
pub fn request(
  connection: Connection,
  method: String,
  params: json.Json,
  decoder: decode.Decoder(a),
) -> Result(#(Connection, Result(a, Nil)), Disconnected) {
  let id = connection.sequence + 1
  let connection = Connection(..connection, sequence: id)
  use _ <- result.try(send_text(connection, rpc.request(id, method, params)))
  await_reply(connection, id, decoder)
}

fn await_reply(connection: Connection, id: Int, decoder: decode.Decoder(a)) {
  use #(connection, text) <- result.try(next_text(connection))
  case rpc.reply(text, id, decoder) {
    NotOurs -> await_reply(connection, id, decoder)
    Answer(value) -> Ok(#(connection, Ok(value)))
    Failed -> Ok(#(connection, Error(Nil)))
    Malformed -> Error(Disconnected("malformed reply"))
  }
}

fn next_text(
  connection: Connection,
) -> Result(#(Connection, String), Disconnected) {
  case connection.queue {
    [Text(text), ..rest] -> Ok(#(Connection(..connection, queue: rest), text))
    [Ping(payload), ..rest] -> {
      use _ <- result.try(send_frame(connection, 10, payload))
      next_text(Connection(..connection, queue: rest))
    }
    [Closed, ..] -> Error(Disconnected("server closed the connection"))
    [Problem(reason), ..] -> Error(Disconnected(reason))
    [] -> {
      use bytes <- result.try(read(connection.socket, connection.deadline))
      let #(inbox, events) = inbox.feed(connection.inbox, bytes)
      next_text(Connection(..connection, inbox: inbox, queue: events))
    }
  }
}

fn await_upgrade(
  socket: Socket,
  key: String,
  buffer: BitArray,
  deadline: Int,
) -> Result(BitArray, Disconnected) {
  case handshake.read(buffer, key) {
    Accepted(rest) -> Ok(rest)
    Rejected(reason) -> Error(Disconnected(reason))
    NeedMore -> {
      use bytes <- result.try(read(socket, deadline))
      await_upgrade(socket, key, <<buffer:bits, bytes:bits>>, deadline)
    }
  }
}

fn read(socket: Socket, deadline: Int) -> Result(BitArray, Disconnected) {
  case remaining(deadline) {
    left if left <= 0 -> Error(Disconnected("timeout"))
    left -> socket.receive(socket, left) |> result.map_error(Disconnected)
  }
}

fn send_text(
  connection: Connection,
  text: String,
) -> Result(Nil, Disconnected) {
  send_frame(connection, 1, bit_array.from_string(text))
}

fn send_frame(
  connection: Connection,
  opcode: Int,
  payload: BitArray,
) -> Result(Nil, Disconnected) {
  frame.encode(opcode, payload, crypto.strong_random_bytes(4))
  |> socket.send(connection.socket, _)
  |> result.map_error(Disconnected)
}

fn remaining(deadline: Int) -> Int {
  deadline - socket.monotonic_ms()
}
