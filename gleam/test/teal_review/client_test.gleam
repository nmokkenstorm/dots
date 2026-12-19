import gleam/list
import teal_review/client
import teal_review/input.{Approve, Reject}

pub fn decision_args_test() {
  let cases = [
    #(Approve(remember: False), ["review", "decide", "approve"]),
    #(Approve(remember: True), ["review", "decide", "approve", "--remember"]),
    #(Reject(remember: False), ["review", "decide", "reject"]),
    #(Reject(remember: True), ["review", "decide", "reject", "--remember"]),
  ]
  list.each(cases, fn(case_) {
    assert client.decision_args(case_.0) == case_.1
  })
}
