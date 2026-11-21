import gleam/list
import gleam/result
import researchmon/thread_id

const canonical = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"

pub fn accepts_the_forms_python_uuid_did_test() {
  let inputs = [
    canonical,
    "0199A1B2-C3D4-7E5F-8A9B-0C1D2E3F4A5B",
    "0199a1b2c3d47e5f8a9b0c1d2e3f4a5b",
    "{0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b}",
    "urn:uuid:0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b",
    "  0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b\n",
  ]
  list.each(inputs, fn(input) {
    assert result.map(thread_id.parse(input), thread_id.to_string)
      == Ok(canonical)
  })
}

pub fn rejects_everything_else_test() {
  let inputs = [
    "",
    "thread",
    "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5",
    "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5g",
    "../etc/passwd",
  ]
  list.each(inputs, fn(input) {
    assert thread_id.parse(input) == Error(Nil)
  })
}
