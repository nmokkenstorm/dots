//// Unix-domain stream sockets, which Gleam's TCP libraries do not reach.

pub type Socket

@external(erlang, "researchmon_ffi", "connect")
pub fn connect(path: String, timeout_ms: Int) -> Result(Socket, String)

@external(erlang, "researchmon_ffi", "send")
pub fn send(socket: Socket, data: BitArray) -> Result(Nil, String)

@external(erlang, "researchmon_ffi", "recv")
pub fn receive(socket: Socket, timeout_ms: Int) -> Result(BitArray, String)

@external(erlang, "researchmon_ffi", "close")
pub fn close(socket: Socket) -> Nil

@external(erlang, "researchmon_ffi", "hold_lock")
pub fn hold_lock(path: String) -> Result(Socket, String)

@external(erlang, "researchmon_ffi", "monotonic_ms")
pub fn monotonic_ms() -> Int

@external(erlang, "researchmon_ffi", "now_seconds")
pub fn now_seconds() -> Int

@external(erlang, "researchmon_ffi", "run")
pub fn run(executable: String, args: List(String)) -> Int

@external(erlang, "researchmon_ffi", "halt")
pub fn halt(status: Int) -> Nil
