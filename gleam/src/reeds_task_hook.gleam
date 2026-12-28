//// reeds-task-hook: publish reeds.project.<slug> and task.<project>.<id> updates from agent lifecycle hooks.

import agy_pane_title
import argv
import dots/env
import dots/proc
import dots/reeds
import dots/tmux
import envoy
import gleam/bool
import gleam/dynamic/decode
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import reeds_name
import reeds_pane_bind
import simplifile

const opt_name = "@reeds_name"

const opt_auto = "@reeds_auto_name"

const opt_task_topic = "@reeds_task_topic"

const opt_task_title = "@reeds_task_title"

pub type HookPayload {
  HookPayload(
    event: String,
    session_id: String,
    conversation_id: String,
    cwd: String,
    prompt: String,
  )
}

pub type ExistingProject {
  ExistingProject(
    slug: String,
    name: String,
    repo: Option(String),
    worktree: Option(String),
    prefixes: List(String),
    default_agent: Option(String),
    chat_topic: String,
  )
}

pub type RepoInfo {
  RepoInfo(
    slug: String,
    is_repo: Bool,
    repo: Option(String),
    worktree: Option(String),
    branch: Option(String),
    short_cwd: String,
    prefixes: List(String),
  )
}

pub type ProjectPublish {
  ProjectPublish(topic: String, body_json: String)
}

pub type TaskOp {
  PublishTask(topic: String, body_json: String, kind: String, title: String)
  FinishTask(topic: String)
  TaskNoop
}

pub fn main() -> Nil {
  let explicit_agent = parse_agent_arg(argv.load().arguments)
  let raw = proc.read_stdin()
  let payload = parse_hook_payload(raw)
  let pane = valid_tmux_pane()
  let cwd = resolve_cwd(payload.cwd)
  let agent_id = resolve_agent_id(explicit_agent, pane, payload)
  let repo = inspect_repo(cwd)

  sync_if_active(payload, pane, agent_id, repo)
  io.println("{}")
}

fn sync_if_active(
  payload: HookPayload,
  pane: Option(String),
  agent_id: String,
  repo: RepoInfo,
) -> Nil {
  let current_topic =
    option.then(pane, tmux.show_pane_option(_, opt_task_topic))
  let current_title =
    option.then(pane, tmux.show_pane_option(_, opt_task_title))
  let op =
    plan_task(payload, pane, agent_id, repo, current_topic, current_title)

  case op {
    TaskNoop -> Nil
    FinishTask(topic) -> {
      let _ =
        reeds.post_whisper(
          topic,
          json.object([#("msg", json.string("session ended"))])
            |> json.to_string,
          "done",
          agent_id,
        )
      clear_pane_task_opts(pane)
    }
    PublishTask(topic, body_json, kind, title) -> {
      case current_topic {
        Some(old) if old != topic -> {
          let _ =
            reeds.post_whisper(
              old,
              json.object([#("msg", json.string("switched project"))])
                |> json.to_string,
              "done",
              agent_id,
            )
          Nil
        }
        _ -> Nil
      }
      sync_project(repo, agent_id)
      let _ = reeds.post_whisper(topic, body_json, kind, agent_id)
      save_pane_task_opts(pane, topic, title)
    }
  }
}

fn sync_project(repo: RepoInfo, agent_id: String) -> Nil {
  use projects_raw <- result_or_nil(reeds.http_get("/projects"))
  use projects <- result_or_nil(parse_projects_response(projects_raw))
  let online_agents = fetch_online_agents()
  case plan_project(repo, agent_id, projects, online_agents) {
    None -> Nil
    Some(pub_req) -> {
      let _ =
        reeds.post_whisper(
          pub_req.topic,
          pub_req.body_json,
          "project",
          agent_id,
        )
      Nil
    }
  }
}

fn fetch_online_agents() -> List(String) {
  case reeds.http_get("/tmux/panes") {
    Ok(raw) -> parse_deliverable_pane_names(raw)
    Error(_) -> []
  }
}

fn result_or_nil(res: Result(a, e), next: fn(a) -> Nil) -> Nil {
  case res {
    Ok(v) -> next(v)
    Error(_) -> Nil
  }
}

pub fn parse_agent_arg(args: List(String)) -> Option(String) {
  case args {
    ["--agent", value, ..] ->
      case string.trim(value) {
        "" -> None
        clean -> Some(clean)
      }
    [_, ..rest] -> parse_agent_arg(rest)
    [] -> None
  }
}

pub fn parse_hook_payload(raw: String) -> HookPayload {
  let trimmed = string.trim(raw)
  use <- bool.guard(trimmed == "", HookPayload("", "", "", "", ""))
  let decoder = {
    use event <- first_string_field(["hookEventName", "hook_event_name"])
    use session_id <- first_string_field(["session_id", "sessionId"])
    use conversation_id <- first_string_field(["conversationId"])
    use cwd <- first_string_field(["cwd"])
    use prompt <- first_string_field(["lastUserInput", "prompt"])
    decode.success(HookPayload(
      event:,
      session_id:,
      conversation_id:,
      cwd:,
      prompt:,
    ))
  }
  json.parse(trimmed, decoder)
  |> result.unwrap(HookPayload("", "", "", "", ""))
}

fn first_string_field(
  keys: List(String),
  next: fn(String) -> decode.Decoder(a),
) -> decode.Decoder(a) {
  decode_first_field(keys, next)
}

fn decode_first_field(
  keys: List(String),
  next: fn(String) -> decode.Decoder(a),
) -> decode.Decoder(a) {
  case keys {
    [] -> next("")
    [k, ..rest] -> {
      use found <- decode.optional_field(
        k,
        None,
        decode.optional(decode.string),
      )
      case found |> option.map(string.trim) {
        Some(v) if v != "" -> next(v)
        _ -> decode_first_field(rest, next)
      }
    }
  }
}

pub fn plan_project(
  repo: RepoInfo,
  agent_id: String,
  existing: List(ExistingProject),
  online_agents: List(String),
) -> Option(ProjectPublish) {
  let found = list.find(existing, fn(p) { p.slug == repo.slug })
  case found, repo.is_repo {
    Error(Nil), False ->
      Some(build_project_publish(
        slug: repo.slug,
        name: repo.slug,
        repo: None,
        worktree: None,
        prefixes: repo.prefixes,
        default_agent: None,
        chat_topic: "chat." <> repo.slug,
      ))
    Ok(_), False -> None
    Error(Nil), True ->
      Some(build_project_publish(
        slug: repo.slug,
        name: repo.slug,
        repo: repo.repo,
        worktree: repo.worktree,
        prefixes: repo.prefixes,
        default_agent: Some(agent_id),
        chat_topic: "chat." <> agent_id,
      ))
    Ok(proj), True -> {
      let agent_online = case proj.default_agent {
        Some(a) -> list.contains(online_agents, a)
        None -> False
      }
      let missing_metadata =
        { proj.worktree == None && repo.worktree != None }
        || { proj.repo == None && repo.repo != None }
      let should_publish = case proj.default_agent {
        None -> True
        Some(a) if a == agent_id -> missing_metadata
        Some(_) -> !agent_online
      }
      case should_publish {
        False -> None
        True -> {
          let merged_repo = option.or(proj.repo, repo.repo)
          let merged_prefixes = case proj.prefixes {
            [] -> repo.prefixes
            existing_prefixes -> existing_prefixes
          }
          let bound_agent = case proj.default_agent {
            Some(a) if a != agent_id && agent_online -> a
            _ -> agent_id
          }
          Some(build_project_publish(
            slug: proj.slug,
            name: proj.name,
            repo: merged_repo,
            worktree: option.or(proj.worktree, repo.worktree),
            prefixes: merged_prefixes,
            default_agent: Some(bound_agent),
            chat_topic: "chat." <> bound_agent,
          ))
        }
      }
    }
  }
}

fn build_project_publish(
  slug slug: String,
  name name: String,
  repo repo: Option(String),
  worktree worktree: Option(String),
  prefixes prefixes: List(String),
  default_agent default_agent: Option(String),
  chat_topic chat_topic: String,
) -> ProjectPublish {
  let base = [
    #("name", json.string(name)),
    #("prefixes", json.array(prefixes, json.string)),
    #("chat_topic", json.string(chat_topic)),
  ]
  let with_repo = case repo {
    Some(r) -> list.append(base, [#("repo", json.string(r))])
    None -> base
  }
  let with_worktree = case worktree {
    Some(w) -> list.append(with_repo, [#("worktree", json.string(w))])
    None -> with_repo
  }
  let with_agent = case default_agent {
    Some(a) -> list.append(with_worktree, [#("default_agent", json.string(a))])
    None -> with_worktree
  }
  ProjectPublish(
    topic: "reeds.project." <> slug,
    body_json: json.object(with_agent) |> json.to_string,
  )
}

pub fn plan_task(
  payload: HookPayload,
  pane: Option(String),
  agent_id: String,
  repo: RepoInfo,
  current_topic: Option(String),
  current_title: Option(String),
) -> TaskOp {
  let topic = "task." <> repo.slug <> "." <> agent_id
  case string.lowercase(payload.event) {
    "sessionend" ->
      case current_topic {
        Some(existing) -> FinishTask(existing)
        None -> FinishTask(topic)
      }
    event -> {
      let state = case event {
        "preinvocation" | "userpromptsubmit" -> "running"
        _ -> "waiting"
      }
      let title = resolve_task_title(payload.prompt, current_title, repo)
      let summary = build_summary(state, repo)
      let fields = [
        #("title", json.string(title)),
        #("state", json.string(state)),
        #("summary", json.string(summary)),
        #("agent", json.string(agent_id)),
      ]
      let with_cwd = case string.trim(repo.short_cwd) {
        "" -> fields
        cwd -> list.append(fields, [#("cwd", json.string(cwd))])
      }
      let with_branch = case repo.branch {
        Some(b) if b != "" ->
          list.append(with_cwd, [#("branch", json.string(b))])
        _ -> with_cwd
      }
      let with_pane = case pane {
        Some(p) -> list.append(with_branch, [#("tmux_pane", json.string(p))])
        None -> with_branch
      }
      PublishTask(
        topic: topic,
        body_json: json.object(with_pane) |> json.to_string,
        kind: "status",
        title: title,
      )
    }
  }
}

fn resolve_task_title(
  prompt: String,
  current_title: Option(String),
  repo: RepoInfo,
) -> String {
  let cleaned = agy_pane_title.clean_intent(prompt)
  case cleaned != "" {
    True -> cleaned
    False ->
      case current_title {
        Some(existing) if existing != "" -> existing
        _ ->
          case repo.is_repo, repo.branch {
            False, _ if repo.short_cwd != "" -> repo.short_cwd
            _, Some(b) if b != "" -> repo.slug <> " (" <> b <> ")"
            _, _ -> repo.slug
          }
      }
  }
}

fn build_summary(state: String, repo: RepoInfo) -> String {
  let prefix = case state {
    "running" -> "working"
    _ -> "waiting"
  }
  case repo.branch, repo.short_cwd {
    Some(b), _ if b != "" -> prefix <> " on " <> b
    _, cwd if !repo.is_repo && cwd != "" -> prefix <> " in " <> cwd
    _, _ -> prefix
  }
}

pub fn parse_projects_response(
  raw: String,
) -> Result(List(ExistingProject), String) {
  let proj_decoder = {
    use slug <- decode.field("slug", decode.string)
    use name <- decode.optional_field("name", "", decode.string)
    use repo <- decode.optional_field(
      "repo",
      None,
      decode.optional(decode.string),
    )
    use worktree <- decode.optional_field(
      "worktree",
      None,
      decode.optional(decode.string),
    )
    use prefixes <- decode.optional_field(
      "prefixes",
      [],
      decode.list(decode.string),
    )
    use default_agent <- decode.optional_field(
      "default_agent",
      None,
      decode.optional(decode.string),
    )
    use chat_topic <- decode.optional_field("chat_topic", "", decode.string)
    decode.success(ExistingProject(
      slug:,
      name: case name {
        "" -> slug
        n -> n
      },
      repo:,
      worktree:,
      prefixes:,
      default_agent:,
      chat_topic:,
    ))
  }
  let root_decoder =
    decode.field("projects", decode.list(proj_decoder), decode.success)
  json.parse(raw, root_decoder) |> result.replace_error("invalid projects json")
}

pub fn parse_deliverable_pane_names(raw: String) -> List(String) {
  let pane_decoder = {
    use name <- decode.field("name", decode.string)
    use deliverable <- decode.optional_field("deliverable", False, decode.bool)
    decode.success(#(name, deliverable))
  }
  let root_decoder =
    decode.field("panes", decode.list(pane_decoder), decode.success)
  case json.parse(raw, root_decoder) {
    Ok(items) ->
      list.filter_map(items, fn(pair) {
        case pair.1 {
          True -> Ok(pair.0)
          False -> Error(Nil)
        }
      })
    Error(_) -> []
  }
}

pub fn derive_repo_info(
  cwd: String,
  git_top: Option(String),
  git_common_parent: Option(String),
  branch: Option(String),
  remote_url: Option(String),
  home: String,
) -> RepoInfo {
  let short_cwd = shorten_home(cwd, home)
  let repo_root = option.or(git_common_parent, git_top)
  case repo_root {
    None ->
      RepoInfo(
        slug: "misc",
        is_repo: False,
        repo: None,
        worktree: None,
        branch: None,
        short_cwd:,
        prefixes: ["task.misc"],
      )
    Some(root) -> {
      let raw_name = env.base_name(root)
      let slug = case reeds_name.sanitize_segment(raw_name, 48) {
        "" -> "misc"
        clean -> clean
      }
      let #(repo, remote_prefixes) = case remote_url {
        Some(url) -> parse_remote(url)
        None -> #(None, [])
      }
      let prefixes =
        list.append(remote_prefixes, ["task." <> slug])
        |> list.unique
      RepoInfo(
        slug:,
        is_repo: True,
        repo:,
        worktree: Some(root),
        branch:,
        short_cwd:,
        prefixes:,
      )
    }
  }
}

pub fn shorten_home(cwd: String, home: String) -> String {
  let clean_cwd = string.trim(cwd)
  let clean_home = string.trim(home)
  case clean_home != "" {
    True if clean_cwd == clean_home -> "~"
    True ->
      case string.starts_with(clean_cwd, clean_home <> "/") {
        True -> "~" <> string.drop_start(clean_cwd, string.length(clean_home))
        False -> clean_cwd
      }
    False -> clean_cwd
  }
}

pub fn parse_remote(url: String) -> #(Option(String), List(String)) {
  let trimmed = string.trim(url)
  let without_git = case string.ends_with(trimmed, ".git") {
    True -> string.drop_end(trimmed, 4)
    False -> trimmed
  }
  let host_and_path = case without_git {
    "https://" <> rest -> string.split_once(rest, "/")
    "http://" <> rest -> string.split_once(rest, "/")
    "ssh://" <> rest ->
      case string.split_once(rest, "@") {
        Ok(#(_, after_at)) -> string.split_once(after_at, "/")
        Error(Nil) -> string.split_once(rest, "/")
      }
    other ->
      case string.split_once(other, "@") {
        Ok(#(_, after_at)) -> string.split_once(after_at, ":")
        Error(Nil) -> Error(Nil)
      }
  }
  case host_and_path {
    Error(Nil) -> #(None, [])
    Ok(#(host, path)) -> {
      let clean_path = string.trim(path)
      let raw_repo = env.base_name(clean_path)
      let repo_slug = case string.starts_with(raw_repo, "did:") {
        True -> ""
        False -> reeds_name.sanitize_segment(raw_repo, 48)
      }
      case string.lowercase(host) {
        "github.com" -> #(Some(clean_path), case repo_slug {
          "" -> []
          r -> ["gh.pr." <> r, "gh.run." <> r]
        })
        "tangled.org" ->
          case string.starts_with(clean_path, "did:") && repo_slug == "" {
            True -> #(None, [])
            False -> #(Some("tangled.org/" <> clean_path), case repo_slug {
              "" -> []
              r -> ["tg.pr." <> r, "tg.pipe." <> r]
            })
          }
        h ->
          case string.contains(h, "gitlab") {
            True -> #(Some(clean_path), case repo_slug {
              "" -> []
              r -> ["gl.mr." <> r, "gl.pipe." <> r]
            })
            False -> #(Some(clean_path), [])
          }
      }
    }
  }
}

fn inspect_repo(cwd: String) -> RepoInfo {
  let home = envoy.get("HOME") |> result.unwrap("")
  let git_top = git_rev_parse(cwd, ["--show-toplevel"])
  case git_top {
    Some(_) -> {
      let git_common_parent =
        git_rev_parse(cwd, ["--path-format=absolute", "--git-common-dir"])
        |> option.then(parent_dir)
      let branch = git_output(cwd, ["branch", "--show-current"])
      let remote_url = git_output(cwd, ["remote", "get-url", "origin"])
      derive_repo_info(
        cwd,
        git_top,
        git_common_parent,
        branch,
        remote_url,
        home,
      )
    }
    None ->
      case find_bare_container(cwd) {
        Some(#(container_root, bare_dir)) -> {
          let remote_url = git_output(bare_dir, ["remote", "get-url", "origin"])
          derive_repo_info(
            cwd,
            None,
            Some(container_root),
            None,
            remote_url,
            home,
          )
        }
        None -> derive_repo_info(cwd, None, None, None, None, home)
      }
  }
}

fn find_bare_container(cwd: String) -> Option(#(String, String)) {
  walk_bare_container(string.trim(cwd), 6)
}

fn walk_bare_container(dir: String, depth: Int) -> Option(#(String, String)) {
  use <- bool.guard(depth <= 0 || dir == "" || dir == "/", None)
  let bare = dir <> "/.bare"
  case is_dir(bare) {
    True -> Some(#(dir, bare))
    False ->
      case parent_dir(dir) {
        Some(parent) -> walk_bare_container(parent, depth - 1)
        None -> None
      }
  }
}

fn is_dir(path: String) -> Bool {
  simplifile.is_directory(path) |> result.unwrap(False)
}

fn git_rev_parse(cwd: String, extra: List(String)) -> Option(String) {
  git_output(cwd, ["rev-parse", ..extra])
}

fn git_output(cwd: String, args: List(String)) -> Option(String) {
  case proc.run_output("git", ["-C", cwd, ..args]) {
    Ok(out) -> non_empty_opt(out)
    Error(_) -> None
  }
}

fn parent_dir(path: String) -> Option(String) {
  let parts =
    path
    |> string.split("/")
    |> list.filter(fn(s) { s != "" })
  case list.length(parts) {
    n if n <= 1 -> None
    n ->
      parts
      |> list.take(n - 1)
      |> string.join("/")
      |> fn(joined) { Some("/" <> joined) }
  }
}

fn resolve_cwd(raw_cwd: String) -> String {
  case string.trim(raw_cwd) {
    "" -> simplifile.current_directory() |> result.unwrap("")
    clean -> clean
  }
}

fn valid_tmux_pane() -> Option(String) {
  case tmux.current_pane() {
    Some(p) ->
      case reeds_pane_bind.is_valid_pane(p) {
        True -> Some(p)
        False -> None
      }
    None -> None
  }
}

fn resolve_agent_id(
  explicit_agent: Option(String),
  pane: Option(String),
  payload: HookPayload,
) -> String {
  let from_pane = option.then(pane, tmux.show_pane_option(_, opt_name))
  case from_pane {
    Some(name) -> name
    None -> {
      let agent = case explicit_agent {
        Some(a) -> a
        None ->
          case payload.conversation_id != "" {
            True -> "agy"
            False -> "claude"
          }
      }
      let seed = case payload.session_id, payload.conversation_id {
        s, _ if s != "" -> s
        _, c if c != "" -> c
        _, _ -> "session"
      }
      let suffix = reeds_name.name_for(seed)
      let bound = reeds_name.sanitize_segment(agent <> "-" <> suffix, 48)
      case pane, bound != "" {
        Some(p), True -> {
          let _ = tmux.set_pane_option(p, opt_name, bound)
          let _ = tmux.set_pane_option(p, opt_auto, bound)
          Nil
        }
        _, _ -> Nil
      }
      bound
    }
  }
}

fn save_pane_task_opts(
  pane: Option(String),
  topic: String,
  title: String,
) -> Nil {
  case pane {
    None -> Nil
    Some(p) -> {
      let _ = tmux.set_pane_option(p, opt_task_topic, topic)
      let _ = tmux.set_pane_option(p, opt_task_title, title)
      Nil
    }
  }
}

fn clear_pane_task_opts(pane: Option(String)) -> Nil {
  case pane {
    None -> Nil
    Some(p) -> {
      let _ = tmux.unset_pane_option(p, opt_task_topic)
      let _ = tmux.unset_pane_option(p, opt_task_title)
      Nil
    }
  }
}

fn non_empty_opt(raw: String) -> Option(String) {
  case string.trim(raw) {
    "" -> None
    clean -> Some(clean)
  }
}
