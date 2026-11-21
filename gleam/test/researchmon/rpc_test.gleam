import gleam/dynamic/decode
import gleam/list
import researchmon/rpc.{Answer, Failed, Malformed, NotOurs}

pub fn reply_test() {
  let detail = decode.at(["detail"], decode.string)
  let cases = [
    #("{\"id\":3,\"result\":{\"detail\":\"x\"}}", Answer("x")),
    #("{\"id\":2,\"result\":{\"detail\":\"x\"}}", NotOurs),
    #("{\"method\":\"thread/started\",\"params\":{}}", NotOurs),
    #("{\"id\":3,\"error\":{\"code\":-1}}", Failed),
    #("{\"id\":3,\"result\":{}}", Malformed),
    #("not json", Malformed),
  ]
  list.each(cases, fn(case_) {
    let #(text, expected) = case_
    assert rpc.reply(text, 3, detail) == expected
  })
}
