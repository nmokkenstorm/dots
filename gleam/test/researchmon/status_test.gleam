import gleam/dynamic/decode
import gleam/json
import gleam/list
import researchmon/status.{Errored, Idle, Running, Unknown, Unloaded, Waiting}

pub fn decodes_every_kind_test() {
  let cases = [
    #("{\"type\":\"active\",\"activeFlags\":[]}", Running),
    #("{\"type\":\"active\"}", Running),
    #("{\"type\":\"active\",\"activeFlags\":[\"waitingOnApproval\"]}", Waiting),
    #("{\"type\":\"active\",\"activeFlags\":[\"waitingOnUserInput\"]}", Waiting),
    #("{\"type\":\"idle\"}", Idle),
    #("{\"type\":\"notLoaded\"}", Unloaded),
    #("{\"type\":\"systemError\"}", Errored),
    #("{\"type\":\"somethingNew\"}", Unknown),
    #("{}", Unknown),
  ]
  list.each(cases, fn(case_) {
    let #(text, expected) = case_
    assert json.parse(text, status.decoder()) == Ok(expected)
  })
}

pub fn summary_test() {
  let cases = [
    #([], "Research: none"),
    #(
      [Idle, Running, Waiting, Running],
      "Research: 2 running | 1 waiting | 1 idle",
    ),
    #(
      [Unknown, Errored, Unloaded],
      "Research: 1 error | 1 unloaded | 1 unknown",
    ),
  ]
  list.each(cases, fn(case_) {
    let #(statuses, expected) = case_
    assert status.summary(statuses) == expected
  })
}

pub fn decoder_is_a_decoder_test() {
  assert decode.run(decode_dynamic_idle(), status.decoder()) == Ok(Idle)
}

fn decode_dynamic_idle() {
  let assert Ok(value) = json.parse("{\"type\":\"idle\"}", decode.dynamic)
  value
}
