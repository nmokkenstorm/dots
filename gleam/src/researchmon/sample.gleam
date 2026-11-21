//// One live reading of every tracked thread.

import envoy
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/result
import researchmon/client.{type Connection, type Disconnected}
import researchmon/socket
import researchmon/status.{type ThreadStatus, Unknown}

const timeout_ms = 5000

pub fn socket_path() -> String {
  let home = envoy.get("HOME") |> result.unwrap("")
  let codex = envoy.get("CODEX_HOME") |> result.unwrap(home <> "/.codex")
  envoy.get("RESEARCHMON_SOCKET")
  |> result.unwrap(codex <> "/app-server-control/app-server-control.sock")
}

/// A thread the server refuses to read counts as unknown; losing the session reports disconnected, never "none".
pub fn line(threads: List(String), path: String) -> String {
  case threads {
    [] -> status.summary([])
    _ ->
      statuses(threads, path, socket.monotonic_ms() + timeout_ms)
      |> result.map(status.summary)
      |> result.unwrap(status.disconnected)
  }
}

fn statuses(
  threads: List(String),
  path: String,
  deadline: Int,
) -> Result(List(ThreadStatus), Disconnected) {
  use connection <- result.try(client.connect(path, deadline))
  let read = {
    let info =
      json.object([
        #(
          "clientInfo",
          json.object([
            #("name", json.string("researchmon")),
            #("version", json.string("0.2")),
          ]),
        ),
      ])
    use #(connection, _) <- result.try(client.request(
      connection,
      "initialize",
      info,
      decode.success(Nil),
    ))
    use connection <- result.try(client.notify(connection, "initialized"))
    read_all(connection, threads, [])
  }
  client_close(read, connection)
}

fn read_all(
  connection: Connection,
  threads: List(String),
  acc: List(ThreadStatus),
) -> Result(#(Connection, List(ThreadStatus)), Disconnected) {
  case threads {
    [] -> Ok(#(connection, list.reverse(acc)))
    [thread, ..rest] -> {
      let params =
        json.object([
          #("threadId", json.string(thread)),
          #("includeTurns", json.bool(False)),
        ])
      let decoder = decode.at(["thread", "status"], status.decoder())
      use #(connection, reply) <- result.try(client.request(
        connection,
        "thread/read",
        params,
        decoder,
      ))
      read_all(connection, rest, [result.unwrap(reply, Unknown), ..acc])
    }
  }
}

fn client_close(
  read: Result(#(Connection, List(ThreadStatus)), Disconnected),
  connection: Connection,
) -> Result(List(ThreadStatus), Disconnected) {
  client.close(connection)
  result.map(read, fn(pair) { pair.1 })
}
