# Neovim worktree picker

Press `<leader>gw` inside a Git repository to open the Telescope worktree and
branch picker. It lists the current and checked-out worktrees along with dirty
state, upstream divergence, branch age, and the latest CI pipeline status. Press
`<C-r>` inside the picker to fetch and refresh Git state.

Pipeline status loads asynchronously for GitHub Actions, GitLab CI, Bitbucket
Pipelines, and public Tangled Spindle pipelines. By default the picker checks
the `origin` remote. To pick another remote for a repository, add a `.env` file
at the repository root:

```dotenv
WORKTREE_CI_REMOTE=tangled
```

You can put provider credentials in that same project-level `.env` file:

```dotenv
# GitHub, either name is accepted
GH_TOKEN=
GITHUB_TOKEN=

# GitLab
GITLAB_TOKEN=

# Bitbucket, use an access token or username with an API token/app password
BITBUCKET_ACCESS_TOKEN=
BITBUCKET_USERNAME=
BITBUCKET_API_TOKEN=
BITBUCKET_APP_PASSWORD=
```

GitHub needs an authenticated `gh` CLI, GitLab needs an authenticated `glab`
CLI, and Bitbucket and Tangled need `curl`. Tangled currently works for public
repositories only. Each provider query times out after 10 seconds and inspects
up to 100 recent runs.

Entries start as `… loading` and change to `✓ passed`, `✗ failed`,
`● running`, `○ pending`, `- none`, or `? unknown` once the provider query
finishes. Missing tools, credentials, or network access fall back to unknown
without blocking the picker.

How `.env` loading works:

- Existing shell environment variables take precedence over `.env`.
- The picker loads only the listed variables and passes them to the provider
  subprocess without changing Neovim's global environment.
- Values are read as literal dotenv strings with no variable expansion.
- Keep the project `.env` ignored by Git.
