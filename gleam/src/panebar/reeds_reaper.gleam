//// Reap stale @reeds_name / @reeds_auto_name / @reeds_task_topic options and
//// tombstone orphaned task.* topics when agent panes exit or close.

import dots/reeds
import gleam/dict.{type Dict}
import gleam/list
import gleam/string
import panebar/pane

pub type ReedsPane {
  ReedsPane(
    id: String,
    command: String,
    reeds_name: String,
    reeds_auto_name: String,
    reeds_task_topic: String,
  )
}

pub type ReapResult {
  ReapResult(
    next_tracked: Dict(String, String),
    tmux_args: List(String),
    done_topics: List(String),
  )
}

pub fn parse_reeds_panes(output: String) -> List(ReedsPane) {
  output
  |> string.split("\n")
  |> list.filter_map(fn(line) {
    case string.split(line, "\t") {
      [
        id,
        _,
        _,
        _,
        _,
        _,
        _,
        _,
        command,
        _,
        _,
        _,
        _,
        _,
        _,
        _,
        _,
        reeds_name,
        reeds_auto_name,
        reeds_task_topic,
      ]
        if id != ""
      ->
        Ok(ReedsPane(
          id:,
          command:,
          reeds_name:,
          reeds_auto_name:,
          reeds_task_topic:,
        ))
      _ -> Error(Nil)
    }
  })
}

pub fn plan_reap(
  previous: Dict(String, String),
  panes: List(ReedsPane),
) -> ReapResult {
  let live_ids = list.map(panes, fn(p) { p.id })
  let closed_topics =
    previous
    |> dict.to_list
    |> list.filter_map(fn(entry) {
      let #(pane_id, task_topic) = entry
      case !list.contains(live_ids, pane_id) && task_topic != "" {
        True -> Ok(task_topic)
        False -> Error(Nil)
      }
    })

  let #(next_tracked, unset_cmds, exited_topics) =
    list.fold(panes, #(dict.new(), [], []), fn(acc, p) {
      let #(tracked, cmds, topics) = acc
      let cmd = pane.normalize_command(p.command)
      case pane.is_agent_command(cmd) {
        True ->
          case p.reeds_task_topic != "" {
            True -> #(
              dict.insert(tracked, p.id, p.reeds_task_topic),
              cmds,
              topics,
            )
            False -> #(tracked, cmds, topics)
          }
        False ->
          case p.reeds_auto_name != "" || p.reeds_task_topic != "" {
            False -> #(tracked, cmds, topics)
            True -> {
              let next_cmds = list.append(cmds, build_unset_cmds(p))
              let next_topics = case p.reeds_task_topic != "" {
                True -> [p.reeds_task_topic, ..topics]
                False -> topics
              }
              #(tracked, next_cmds, next_topics)
            }
          }
      }
    })

  let tmux_args =
    unset_cmds
    |> list.intersperse([";"])
    |> list.flatten
  let done_topics =
    list.append(closed_topics, list.reverse(exited_topics))
    |> list.unique

  ReapResult(next_tracked:, tmux_args:, done_topics:)
}

fn build_unset_cmds(p: ReedsPane) -> List(List(String)) {
  let clear_name = case
    p.reeds_auto_name != "" && p.reeds_name == p.reeds_auto_name
  {
    True -> [["set-option", "-puq", "-t", p.id, "@reeds_name"]]
    False -> []
  }
  let clear_auto = case p.reeds_auto_name != "" {
    True -> [["set-option", "-puq", "-t", p.id, "@reeds_auto_name"]]
    False -> []
  }
  let clear_task = case p.reeds_task_topic != "" {
    True -> [
      ["set-option", "-puq", "-t", p.id, "@reeds_task_topic"],
      ["set-option", "-puq", "-t", p.id, "@reeds_task_title"],
    ]
    False -> []
  }
  list.flatten([clear_name, clear_auto, clear_task])
}

pub fn publish_done_topics(topics: List(String)) -> Nil {
  list.each(topics, fn(topic) {
    let _ =
      reeds.post_whisper(
        topic,
        "{\"msg\":\"session ended\"}",
        "done",
        "panebar",
      )
    Nil
  })
}
