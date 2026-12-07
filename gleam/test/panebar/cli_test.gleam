import gleam/list
import gleam/result
import panebar/cli.{Daemon, Status, Tick}

pub fn parse_test() {
  let cases = [
    #([], Ok(Status)),
    #(["status"], Ok(Status)),
    #(["tick"], Ok(Tick)),
    #(["--daemon"], Ok(Daemon)),
    #(["daemon"], Ok(Daemon)),
  ]
  list.each(cases, fn(c) {
    let #(args, expected) = c
    assert cli.parse(args) == expected
  })
}

pub fn parse_errors_test() {
  assert result.is_error(cli.parse(["bogus"]))
  assert result.is_error(cli.parse(["tick", "extra"]))
}
