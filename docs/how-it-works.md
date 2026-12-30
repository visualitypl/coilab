# How coi works in this setup

Verified against coi v0.13.0 (source + experiments, 2026-09-29 – 2026-10-04)
and rechecked in the v0.16.0 source (2026-11-09). Code references are paths
in https://github.com/coipond/coi (formerly mensfeld/code-on-incus) at v0.16.0.

**Upgrade to v0.20.0 (2026-12-26)**, from v0.18.0. Checked at runtime in a
smoke container:
- Host tool configs are read-only when present (#1200; the full list is
  `protected_paths` in coi's `default_config.toml`), `.tool-versions` among
  them. Git can't replace such a file: `git checkout` of a branch with other
  versions "succeeds", keeps the old file and shows it as modified, so a
  `git commit -a` reverts the versions. The protection stays: mise reads
  `.tool-versions` on the host, and an entry like `npm:<pkg>` or a `ref:`
  version can run code there on install. (It was briefly made writable with
  `[security] writable_paths` and reverted.) The profiles' `CONTEXT.md`
  tells Claude not to commit such a file and to ask the developer to change
  it on the Mac.
- `coi health` reports "Restricted mode broken: external internet not
  accessible": its probe container can't reach `https://api.anthropic.com`
  within 5 s. A smoke container in restricted mode reaches it, github.com
  and rubygems.org; treat it as a false alarm unless a session fails too.
- The installer, run as an upgrade in the Lima VM, created an unused
  `btrfs-pool` (sparse, 135 GiB) and failed to switch the default profile to
  it ("At least one instance relies on this profile's root disk device"):
  the containers stay on `zfs-pool`.
- A critical monitor match pauses a persistent container instead of
  deleting it (#1222); default CPU (50%, a weight), memory (80%, soft) and
  process (10000) limits apply to every container (#1224).

## Layers

macOS → Lima VM `coi` (Ubuntu 24.04 arm64, `vz`, virtiofs) → Incus + coi →
one unprivileged system container per project (systemd, own services).

- **Lima VM**: Incus needs a Linux kernel. Mounts keep their Mac paths inside
  the VM. Lima forwards ports from the VM's `127.0.0.1` to the Mac.
- **Incus**: `raw.idmap` maps the container's `code` (1000) to the Mac user
  (501), so files written in `/workspace` have the right owner on the Mac.
- **`coi shell`**:
  - container name = hash of the workspace path
  - mounts the workspace at `/workspace`
  - read-only protected paths, plus empty bind-mounts over `secret_paths`
  - copies `settings.json` and `.claude.json` into the container
  - runs `[defaults.env_commands]` in the VM and passes the output as env vars
    (here: `CLAUDE_CODE_OAUTH_TOKEN`, a placeholder; the token itself stays
    with the gateway, see "The gateway")
  - forwards the project's gateway socket (`[[sockets]]` in the profile
    `coilab` generates): the container's only way out
  - appends coi's sandbox context and the profile `CONTEXT.md` to `~/.claude/CLAUDE.md`
  - per-container nftables, port proxies, a monitor that auto-pauses/kills
    on suspicious activity
  - runs tmux with `claude --permission-mode bypassPermissions`
  - Claude draws full-screen (tmux's alternate screen, `history_size` 0), so
    `capture-pane` returns the visible screen and no scrollback. `cl log`
    reads the conversation from Claude's transcript instead: the newest
    `/home/code/.claude/projects/-workspace/*.jsonl` in the container,
    filtered on the Mac with `jq` (main chain only, text blocks only).
- **HTTP path**: Mac `localhost:<port>` → limactl → incusd proxy (VM) →
  server in the container.
- **Persistence**: code on the Mac. Gems, packages and DB data in persistent
  containers. Conversation history in the VM's `~/.coi/sessions-claude/`.
  Processes don't survive `close`.

## Configuration loading

- `COI_CONFIG` (written to the VM's `/etc/environment` by the provision
  script in `lima.yaml`; Lima's `env:` can't template the Mac user) is a
  trusted config path. coi also scans
  `dirname($COI_CONFIG)/profiles/` (`internal/config/defaults.go`,
  `GetConfigPaths`, `GetProfileParentDirs`). `~/.coi/config.toml` and
  `~/.coi/profiles/` in the VM are scanned too. They are kept empty, because
  the same profile name in two locations is an error.
- A project's own `.coi/config.toml` is **untrusted** and sanitized: it can't
  pick the default profile, define prompts or env commands, or widen security.
- Profile inheritance (`internal/config/merge.go`, `mergeProfiles`):
  - maps (`environment`, `env_commands`, `prompts`) deep-merge
  - arrays and `[ports]` are replaced
  - scalars: the child wins, including `context`. There is one context file
    per profile, and it's appended to coi's sandbox context.
  - `tool.context_file` would *replace* coi's sandbox context. Not used here.
- Claude seed (`internal/vmhost/machome.go`): on a Mac VM, coi looks at each
  virtiofs mount under `/Users`, takes `<mount>/.claude` from the first
  non-empty one (sorted), and its sibling `<mount>/.claude.json`. Here only
  the `home/` mount has them. coi copies `.credentials.json`, `settings.json`,
  `config.yml` and `CLAUDE.md` from that `.claude/`. Anything placed there
  reaches every container. It only reads these files and never writes back.
  Then it merges its own keys into `settings.json`, one level deep (an `env`
  block is merged key by key, `internal/session/setup_helpers.go`,
  `mergeJSONSettings`): bypass mode, and from `[tool.claude]` the
  `effortLevel` plus `ANTHROPIC_MODEL` and `CLAUDE_CODE_EFFORT_LEVEL`
  (`internal/tool/tool.go`, `GetSandboxSettings`). The env var locks the
  effort level.
- No per-profile Claude settings: `[[credentials]]` copies run after that
  merge (`internal/session/setup.go`, phase order), so a profile copying its
  own `settings.json` would drop bypass mode. Plugins in `home/` therefore
  reach every stack.
- Git identity (`internal/cli/shell.go`): `[git] name/email`, else the Mac's
  gitconfig, else the VM's global gitconfig. The Mac's is found only through
  a mount of `/Users/<user>` itself (`machome.go`); this setup mounts
  subfolders, so coi uses the VM's, which `setup.sh` copies from the Mac.
- `[defaults.env_commands]` (`internal/cli/env_commands.go`, used by both
  `coi shell` and `coi run` via `buildContainerEnv`): each command runs with
  `sh -c` in the VM at session start, and its trimmed stdout becomes an env
  var. A failing command aborts the launch. Trusted config only. The
  command inherits coi's working directory, which `coilab` and the `coi`
  function set to the project's folder, so `basename "$(pwd)"` is the
  project name: per-project secrets in `home/secrets/<project>.env` rely on
  it (verified 2026-12-10). Those entries aren't in `coi/config.toml`:
  `coilab` writes them into the profile it generates in `~/.coi/profiles`
  (`run_profile`), one per name in the file; a profile's `env_commands`
  merge over `[defaults.env_commands]` (`internal/config/merge.go`), and
  `~/.coi` is a trusted profile directory (`isTrustedProfileDir`).

## Isolation between projects (verified 2026-09-29)

- **Files**: a container sees only its `/workspace` (plus masks and
  placeholders). Not `~/coilab`, not other projects, not this configuration.
- **Network** since 2026-12-27: `allowlist` with one entry that routes
  nowhere, so a container has no network at all; its way out is the gateway
  (below). What follows describes coi's `restricted` mode, the setting until
  then:
  - the VM itself (the bridge gateway: `10.166.11.1` where `setup.sh` made
    the network, another address where coi's installer did) accepts only
    DHCP, DNS and a rate-limited ping from a container since v0.17 (#981);
    every other port, Lima's sshd included, is rejected (checked 2026-12-27
    on v0.20.0: the `input` chain of `nft list table ip coi`)
  - `10.0.0.0/8` (other containers), `172.16/12`, `192.168/16` and
    `169.254/16` are rejected
  - IP/ARP anti-spoofing on the veth
  - the internet is open
- **Shared**: the VM kernel, the gateway (each project on its own socket;
  the Claude token is in the gateway's process only), and the conversation
  history of all projects in the VM.

## Claude in coi vs Claude on the Mac

- **Prompt**: coi injects ~6 KB into `~/.claude/CLAUDE.md` ("COI Sandbox
  Context": full autonomy, don't ask for confirmation, environment table,
  ports, limitations), plus the profile `CONTEXT.md`. A copy is in
  `~/SANDBOX_CONTEXT.md`.
- **Permissions**: `bypassPermissions`. Managed settings
  (`/etc/claude-code/managed-settings.json`) set `disableAutoMode` and
  `includeCoAuthoredBy: false`, and a git hook strips AI attribution from
  commits.
- **Protected branches** (coi ≥ 0.14, `internal/session/git_attribution.go`):
  root-owned `pre-commit`, `pre-merge-commit`, `pre-push` and
  `reference-transaction` hooks, set through a global `core.hooksPath`,
  refuse commits on and pushes to the names in `[git] protected_branches`,
  and moving such a branch to commits the remote doesn't have. Exact names
  only. The sandbox context gets a "Protected Branches" section listing them.
  A repo-local `core.hooksPath` (husky) bypasses the hooks. `--no-verify`
  skips `pre-commit` and `pre-push`, but `reference-transaction` still
  refuses local commits on a protected branch, so it only gets a push from
  another branch through (`git push --no-verify origin HEAD:main`). Only
  GitHub-side protection is a real backstop.
- **Plugins from `home/.claude/settings.json`** (verified 2026-12-10, Claude
  Code 2.1.341): an interactive session installs `extraKnownMarketplaces` and
  `enabledPlugins` in the background, after it starts. In a fresh container
  that took about 2.5 minutes; until then the plugin's skills are missing
  from the session, and `claude plugin list` doesn't show them. A headless
  `claude -p` (`coi run --prompt`, `coilab task`) installed nothing, so a
  task in a container that never had a session has no marketplace plugins.
  A github marketplace `source` takes `"ref"` (branch, tag or full commit);
  `rpi-v2@visuality` is pinned to a commit of visualitypl/visuality-marketplace
  (the full SHA in `ref`, Claude Code 2.1.324 or later; a tag can be moved).
  A new plugin release means a new SHA in `home/.claude/settings.json`.
  Checked again 2026-12-27 (Claude Code 2.1.358, closed network, fresh
  `base` containers): the first session only clones the marketplaces, and
  `installed_plugins.json` stays empty for at least six minutes; the
  plugins are there within a minute of the container's second session.
  The same with the tag and with the commit, with and without the kernel
  hardening of `base`. So a project's very first session has no
  marketplace plugins; `claude plugin install <name>@<marketplace>` in
  that session installs one at once.
- **Not present**: the Mac's auto-memory, personal skills, plugins beyond the
  ones in `home/.claude/settings.json`, MCP servers, claude.ai connectors
  (`disableClaudeAiConnectors`), statusline, Remote Control. Anthropic's
  built-in `anthropic-skills:*` stay.

## Verified behaviors and fixes

- **Model and effort per run** (verified 2026-12-08, v0.18.0): `[tool.claude]`
  `model`/`effort_level` merge from a profile (`internal/config/merge.go`,
  `mergeScalar`) and a child profile inherits `context` when it sets none
  (`mergeProfiles`). `coilab start/task --model/--effort` writes
  `~/.coi/profiles/<profile>--<model>--<effort>/config.toml` in the VM (a
  trusted scan location; `inherits` the project's profile) and runs with it.
  On a reused persistent container coi doesn't seed `settings.json` again
  ("Reusing existing claude config"); it only updates the container's
  environment (`internal/session/setup_toolenv.go`), and the `env` block left
  in `settings.json` from the first seed wins over it. So `coilab` drops
  `effortLevel`, `env.ANTHROPIC_MODEL` and `env.CLAUDE_CODE_EFFORT_LEVEL` from
  `~/.claude/settings.json` and `~/.claude.json` of a stopped container with
  `incus file pull/push` before reusing it. Starting the container first
  doesn't work: coi then takes slot 1 as occupied and creates slot 2.
  Checked on one container in a row: sonnet/high, default (opus/medium),
  fable/max sessions, a fable/low task and a default task.
  The same pass brings the container's `settings.json` up to date with
  `home/.claude/settings.json` (`internal/session/setup_phase_tooling.go`
  never re-seeds it on reuse, so a container kept the plugins of its first
  run: hoblin's `rpi` instead of `rpi-v2`): `enabledPlugins` and
  `extraKnownMarketplaces` are taken whole from `home/`, everything else is
  merged over the container's copy (`jq '*'`), which keeps the keys coi
  merged in at the first seed. Claude installs a newly listed plugin in the
  background at session start, and a session asked to run its command
  picks it up then (verified 2026-12-11: `rpi-v2` in a reused container).
  A plugin already installed is not updated, though (verified 2026-12-30,
  Claude Code 2.1.358): after a new `ref` the container's marketplace clone
  moved to it and the new version sat in the plugin cache, but
  `installed_plugins.json` kept `rpi-v2` at 1.0.0 for two weeks of sessions,
  so its newer skills were missing. The same pass therefore drops a plugin
  from `installed_plugins.json` when its `gitCommitSha` isn't the `ref` its
  marketplace is pinned to in `home/`; Claude installs it again at the
  session's start (kaizapp-api: 1.0.0 to 1.2.0, recorded at the new ref, so
  the next start keeps it). Smoke checks of a plugin release need a
  container that had the old version, not a fresh one.
  A message `coilab send` pastes reaches Claude as pasted text, so a slash
  command at its start isn't run as a command; the worker loads the skill
  itself when the plugin is installed.

- **Monitoring**: the default 50 MB threshold froze the container during
  `mise install ruby`. The write detector counts container-wide cgroup IO and
  reuses `file_read_threshold_mb`, so it's raised in `coi/config.toml`.
- **Non-login shell**: Claude's Bash tool doesn't run `mise activate`, so
  without help `ruby` isn't on PATH. Fixed by putting the mise shims on `PATH`
  in `base` `[environment]`.
- **Version files**: `MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS` in `base` makes
  mise honor `.ruby-version`, `.node-version`/`.nvmrc` and `.python-version`.
  A missing version needs `mise install`; Ruby comes as a prebuilt binary in
  ~10 s.
- **pnpm 12 from `coi-default`** (`npm:pnpm`) fails with `SyntaxError`, because
  its native binary is never installed. `coi-base` switches to mise's
  standalone `pnpm`, so every stack has it.
- **Published ports** (`internal/container/manager.go`, `AddHostPortDevice`):
  an Incus proxy device listens on the VM's `127.0.0.1:<host port>` and
  connects to `127.0.0.1:<container port>` in the container, so servers bound
  to container-localhost are reachable. Pool ports have host port = container
  port; a `[[ports.map]]` host port is auto-allocated per workspace unless
  `host` pins it. A server whose URL is embedded in pages (Vite with
  vite_rails' `skipProxy`, AnyCable, Storybook) therefore needs a pool port.
- **`secret_paths`** are `filepath.Glob` patterns relative to the workspace
  root, with no recursion (`internal/session/secret_masks.go`), so nested
  paths are listed explicitly. The one exception is a trailing `/**`, which
  masks the whole directory (`secrets/**`). The `hardened` preset masks
  `database.yml`, which breaks Rails. Masks hide files only: a secret that
  was ever committed is still readable from `.git` (`git show`).
- **Protected-path placeholders** are created in the workspace on the host:
  `.claude/settings.json`, `.claude/settings.local.json`,
  `.codex/config.toml`, `.husky/`, `.vscode/`.
- **Masked files** show as modified (` M`) in git inside the container,
  because they're empty there. Use `git update-index --skip-worktree` on the
  host so a `git add -A` can't commit them.
- **Status line**: coi copies only `settings.json`, `.credentials.json`,
  `config.yml` and `CLAUDE.md` from `~/.claude` (`internal/tool/credentials/catalog.toml`),
  and `coi build` pushes only the build script into the build container
  (`internal/image/builder.go`). So the script is embedded in
  `coi/profiles/base/build.sh` and installed as `/usr/local/bin/claude-statusline`,
  with `jq`, which coi-default lacks. The folder segment shows `workspace`:
  the workspace is always mounted there, and coi's context file has no host
  path either.
- **Dev servers** need a TTY: `nohup bin/dev &` dies (tailwind watch exits,
  then foreman stops web). The context files point Claude to a tmux window.
- **`coi run -- <cmd>`** doesn't seed Claude config. `coi run --prompt` does,
  exactly like `coi shell`, so use it to verify what Claude sees.
- **Moving a project folder** gives it a new container and loses `--resume`
  history (identity = path hash).
- Symlinks and `git worktree` don't work in `projects/`: targets / `.git`
  live outside the mount.

- **Claude auth** (2026-10-05): a seeded `.credentials.json` dumped from the
  Keychain died within hours. Claude on the Mac rotated the refresh token, so
  every container started logged out, and a login inside a container isn't
  written back. Now `claude setup-token` (1 year, no rotation) is injected as
  `CLAUDE_CODE_OAUTH_TOKEN` (since 2026-12-27 a placeholder: the gateway
  holds the token). Verified with no `.credentials.json` in the
  container: headless `coi run --prompt` works, and `coi shell` goes straight
  to the prompt after the folder-trust dialog. Claude hides the var from its
  Bash tool, but it's still in `/proc/<pid>/environ` of the `code` user. The
  banner says "Claude API" instead of the plan, and the startup effort showed
  `medium` despite `effortLevel: "xhigh"` (xhigh is selectable via `/effort`).
- **Folder trust** (2026-10-05): Claude stores it per path in `~/.claude.json`
  (`projects["/workspace"].hasTrustDialogAccepted`). The workspace is always
  `/workspace`, so one entry in `home/.claude.json` covers every project. coi
  copies the file and merges only its sandbox settings on top, so the entry
  survives (checked with `jq .projects ~/.claude.json` in a container). The
  container is the trust boundary anyway: coi runs Claude in bypass mode.

- **GitHub access** (2026-11-06): `~/.ssh/coi-agent.sock` on the Mac, a
  symlink to 1Password's SSH agent socket, reaches the VM through a Lima
  reverse socket forward (`portForwards` with `reverse: true`; Lima follows
  the symlink) at `~/.ssh/coi-agent.sock`; `/etc/environment` sets
  `SSH_AUTH_SOCK` to it, and coi (`[ssh] forward_agent`) adds an Incus proxy
  device for it at `/tmp/ssh-agent.sock` in the container
  (`internal/session/setup_ssh.go`). It doesn't depend on the Mac shell's
  `SSH_AUTH_SOCK` or on how `limactl` was started. The socket in the VM
  exists even while 1Password isn't running; `ssh-add -l` then fails with
  "communication with agent failed". With 1Password set to "Ask approval
  for each new: request", every signature from a container prompted on the
  Mac: three signatures in a row, three prompts, and nothing was remembered.
  Listing keys (`ssh-add -l`) doesn't prompt. A denied prompt fails at once
  with "agent refused operation" (exit 255). `agent.toml` limiting the agent
  to the `coi` vault hid a key in Private from the Mac, the VM and the
  container. After `limactl stop` and `start`, the forward came back by
  itself. With the link pointing at `none` (`--no-1password`), sessions
  start normally, `ssh-add -l` fails and `ssh git@github.com` gets
  "Permission denied (publickey)". Restricted network mode allows
  `github.com:22`. 1Password's `settings.json` (in its group container) holds
  `"sshAgent.enabled": true` and `"sshAgent.sshAuthorizatonModel": "request"`
  (sic) in plain text, plus a second block of hashes under the same keys;
  `setup.sh` greps the plain values. `.git/config` is a protected (read-only) path, so
  `git push -u` and `git config` in the repo fail with "Device or resource
  busy".
- **What a 1Password prompt is for** (2026-11-08): the prompt shows only
  "ssh" and the key; SSH carries nothing about the git operation. coi-base
  sets `core.sshCommand` in `/etc/gitconfig` to `/usr/local/bin/coi-git-ssh`,
  which reads git's remote command (`git-upload-pack` = fetch/pull,
  `git-receive-pack` = push, plus the repo) and the parent `git` command line
  (`ps`), shows them in a `tmux display-popup` (coi runs Claude in the tmux
  session `coi-<container>`, so `$TMUX` is set) and on stderr, closes the
  popup when ssh returns and shows the result with `display-message`. Its
  stdin/stdout are git's protocol channel, so every tmux call is detached from
  them. Verified in a container: parsing, stderr line, exit code kept, no hang
  without a tmux client, data passes through after an approval. Only git's
  SSH calls go through it; a direct `ssh` call bypasses it. A status-line
  message alone (first version) was too fleeting to rely on.
- **Fetch over HTTPS, push over SSH** (2026-11-08): with `insteadOf` (all
  traffic over SSH), Claude Code's plugin marketplace updates at session start
  needed the key and raised a 1Password prompt. `pushInsteadOf` keeps public
  fetches anonymous over HTTPS. That wasn't enough: for GitHub `owner/repo`
  plugin sources Claude Code first probes `ssh -T git@github.com` itself
  (seen in the coi audit log as connections to github.com:22, and with a
  logging fake `ssh`), bypassing git and the wrapper, and uses HTTPS only when
  the probe fails. `CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1` (env in
  `home/.claude/settings.json`, documented in Claude Code's env-vars page)
  removes the probe; marketplaces still clone over HTTPS.
- **GitHub access model** (decided 2026-11-07): a separate GitHub account,
  invited only to repos the developer trusts agents with, plus per-request
  approval in 1Password. Inside those repos nothing on GitHub's side stops a
  deletion or a push to `main`. GitHub can enforce that only with rulesets
  (or branch protection), per repo, by its admins, on the owner's plan
  (private repos: org Team/Enterprise or personal Pro; a free personal
  account gets 403 "Upgrade to GitHub Pro"). Neither keys nor fine-grained
  tokens can be limited per branch. That was too invasive for client repos,
  so it was dropped; a ruleset script (`github-grant.sh`) is in git history
  at 0beab66.

- **The gateway, first as a prototype: Claude without the token in the
  container** (2026-12-27, coi v0.20.0, Claude Code 2.1.358; "The gateway"
  below is what the setup runs now). A reverse proxy in the VM (Caddy 2.6
  from apt) forwards to `https://api.anthropic.com` and sets
  `Authorization: Bearer <token>` itself, reading the token from
  `home/.claude-oauth-token` at start. The container gets
  `CLAUDE_CODE_OAUTH_TOKEN` with a placeholder (a profile's `env_commands`
  entry overrides the default one) and `ANTHROPIC_BASE_URL` pointing at the
  gateway. Claude stays in subscription mode (the banner says "Claude
  subscription"); a headless `coi run --prompt` and an interactive session
  both work, with tools, WebSearch (it runs on Anthropic's side) and the
  usage limits in the status line. The gateway saw only `POST
  /v1/messages` and `HEAD /api/hello`. WebFetch fails ("Unable to verify if
  domain ... is safe to fetch"), and so does the auto-update: the container
  had no network.
  - Transport: the gateway listens on a Unix socket in the VM, coi forwards
    it (`[[sockets]]`, an Incus proxy device; the socket in the container
    belongs to `code`, mode 0600), and `systemd-socket-proxyd` in the
    container (a `.socket` unit on `127.0.0.1:8377`, part of systemd, so
    nothing to install) relays to it. Loopback connections aren't checked
    by the monitor.
  - With the gateway on the bridge address instead (`allowed_domains =
    ["<gateway>:8377"]`), the firewall let it through, but the monitor
    paused the container (upstream question 29).
  - The network was `mode = "allowlist"` with one entry that routes nowhere
    (`192.0.2.1:9`; coi refuses an empty list, question 30): no internet,
    no DNS, no port of the VM.
- **Gateway prototype, second part: everything else through the same
  socket, filtered by host name** (2026-12-27; still a prototype). No
  packaged tool does it alone: squid and tinyproxy listen on TCP only, and
  the socket a request arrives on is what tells projects apart; HAProxy
  listens on sockets but can't end a `CONNECT`; apt's Caddy has no forward
  proxy. So a script of about 230 lines, Python's standard library only,
  listens on one socket per project, reads that project's list of hosts on
  every request, resolves the name itself and connects only to a public
  address (an allowed name, or `*`, never reaches the VM, the Mac or
  another container), logs each decision, and hands requests in origin
  form (`POST /v1/messages`) to the Caddy above.
  - In the container the one relay port is both `ANTHROPIC_BASE_URL` and
    `HTTP(S)_PROXY` (upper and lower case), with `NO_PROXY` for localhost.
    Through it, in a `base` container with no network: `git clone` over
    HTTPS, `npm install`, `pnpm add`, `pip install`, `mise use ruby`,
    `bundle install` (rails, pg), `apt-get update` under `sudo`, and
    Playwright's browser download all worked.
  - Hosts those reached: `github.com`, `*.githubusercontent.com`,
    `registry.npmjs.org`, `rubygems.org`, `index.rubygems.org`, `pypi.org`,
    `files.pythonhosted.org`, `mise-versions.jdx.dev`,
    `tuf-repo-cdn.sigstore.dev`, `cdn.playwright.dev`,
    `playwright.download.prss.microsoft.com`, `storage.googleapis.com`, on
    port 80 `archive.ubuntu.com` and `security.ubuntu.com`, and the image's
    extra apt sources (`download.docker.com`, `deb.nodesource.com`,
    `cli.github.com`). With the list closed to them (without
    `storage.googleapis.com` and the extra apt sources) the installs still
    worked and other hosts got `403`.
  - Claude Code under a closed list: the session works. It also calls
    `api.anthropic.com` directly, past `ANTHROPIC_BASE_URL` (17 refused
    tunnels in a short session), and `downloads.claude.ai` for its update.
    WebFetch needs the first: its check of the page's domain fails, for
    every domain, listed or not. Allowing a tunnel to `api.anthropic.com`
    would let a container talk to Anthropic with any account, which the
    gateway exists to prevent.
  - The monitor reported nothing new for the container (loopback
    connections aren't checked); "Environment variable scanning detected"
    warnings appear in every project's log.

## The gateway (in the setup since 2026-12-27)

What the two prototype entries above found, built in:

- **In the VM**, two services written by `setup.sh` and run as the VM user
  from the read-only `coi/` mount: `coilab-anthropic` (Caddy on
  `/run/coilab-anthropic/anthropic.sock`; `anthropic-proxy.sh` reads the
  token into its environment at start; Caddy's autosaved config holds the
  placeholder `{env.COILAB_TOKEN}`, not the value) and `coilab-gateway`
  (`coilab-gateway.py`: a socket per project in
  `/run/coilab-gateway/sockets/`, for every `<project>.hosts` in
  `/etc/coilab-gateway/policies/`, looked for every 2 s). Decisions go to
  the journal as JSON lines; `coilab policy <name>` reads the refusals from
  there. Nothing listens on the network.
- **Requests to Anthropic** (origin form, `POST /v1/messages`): the gateway
  sends one on only when its path is in `coi/gateway/anthropic.paths`
  (read on every request; no file: none), and makes it the only request of
  its connection (`Connection: close`), so the next one is checked and
  logged too. Before that it read only the first request of a connection
  and spliced the rest, so a later one could name any path and left no log
  line. A request line or header that ends in a bare LF is refused: Go's
  HTTP server (Caddy) would split lines there, this script wouldn't.
  Verified 2026-12-27 (Claude Code 2.1.358): an interactive session with a
  tool call and a WebSearch works, every request is `POST /v1/messages`
  (six for that exchange, each logged), and nothing else was asked for
  through `ANTHROPIC_BASE_URL`; `/api/hello` and
  `/v1/messages/count_tokens` are on the list for the calls seen in the
  prototype and for token counts.
- **Checked: what a request asks Anthropic to do.** The API has tools that
  run on Anthropic's side and reach out (web fetch, the MCP connector with a
  server URL in the request), so a request to `/v1/messages` was another way
  out of a closed or sealed project, past the path check. A plain `curl`
  with only the OAuth beta header gets `429 rate_limit_error`, but the same
  request with a `system` block of exactly "You are Claude Code, Anthropic's
  official CLI for Claude." gets `200`: that one string is all that gates a
  hand-crafted request, and anything in a container can send it. Verified
  2026-12-27 from a sealed container (the developer's token): such a request
  with a `web_fetch` server tool fetched `https://example.com` and got its
  text back. So the gateway now reads the body of every request it sends to
  Anthropic (Content-Length or chunked, `Expect: 100-continue` answered,
  capped at 32 MB), parses it strictly (duplicate keys and `\u` escapes
  don't hide a tool), and refuses `mcp_servers` or any `tools` entry whose
  `type` is not `custom` or a `web_search` variant (`anthropic_body_ok`).
  Claude Code's own tools are custom tools and its WebSearch is the
  `web_search` server tool, so a normal session is unaffected (verified: a
  `web_search` request and a real headless task still work; `web_fetch` and
  `mcp_servers` get 403).
- **Checked: the host name inside a tunnel.** The gateway used to allow a
  `CONNECT` by the name in it and then pass bytes without reading the TLS
  hello. Found 2026-12-27 in a closed smoke project: `curl --connect-to
  www.cloudflare.com:443:registry.npmjs.org:443
  https://www.cloudflare.com/cdn-cgi/trace` answered (`h=www.cloudflare.com`)
  through the tunnel the list allows for `registry.npmjs.org`, while the same
  URL asked for directly was refused — so a closed project could reach any
  site served from the same CDN addresses as a host on its list (Cloudflare
  for npm; Fastly for RubyGems, PyPI and GitHub's content hosts). Now, for a
  `CONNECT` to port 443 that a specific host (not `*`) allowed, the gateway
  reads the ClientHello, requires its SNI to be the `CONNECT` host, and
  refuses an encrypted hello (ECH), which hides the name. The same `curl`
  attack now fails (`TLS connect error ... unexpected eof`) while npm, PyPI,
  RubyGems and GitHub over HTTPS and `pip download` keep working (SNI equals
  the host). Skipped for `*` (open: any name is allowed, so Chromium's ECH is
  untouched there) and for ports other than 443 (git over SSH on 22). ECH on
  443 in a closed project is refused: no project here drives Chromium at an
  external host over a closed tunnel (coi-screenshot and system tests use
  `localhost`, which is loopback, not the gateway). A sealed project has no
  tunnels.
- **In `coi/config.toml`**: no network (`allowlist`, one entry that routes
  nowhere), `ANTHROPIC_BASE_URL` and the proxy variables in
  `[defaults.environment]`, a placeholder for `CLAUDE_CODE_OAUTH_TOKEN`.
  The socket is not there: `[[sockets]]` from a profile are appended to the
  config's (`internal/config/merge.go`), and its host path is per project,
  so `coilab` puts it in the profile it generates for every start
  (`~/.coi/profiles/<project>--<profile>--<model>--<effort>`). A session
  started without that profile reaches nothing. `coi build` always uses
  open networking for its build container
  (`internal/image/builder.go`, `EnsureOpenModeRules`) and doesn't apply
  `[defaults.environment]`, so image builds are unaffected.
- **In the container**: `coilab-gateway.socket` on `127.0.0.1:8377` and
  `systemd-socket-proxyd` to `/run/coilab-gateway.sock`, pulled in by a
  drop-in for `sockets.target` (plain files, no `systemctl enable`), from
  `coi-base`. `coilab` pushes the same files into a stopped container made
  from an older image (`incus file push -p`; verified: the next session
  has the relay, Claude works, nothing else in the container changes).
  Also from the image: `env_keep` for the proxy variables under `sudo`
  (`sudo apt-get update` then goes through the gateway), a `ProxyCommand`
  for `github.com` (`nc -X connect`; `ssh -T git@github.com` reached GitHub
  through it) and a proxy drop-in for the Docker daemon.
- **Policies**: `state/policy/<project>.mode` and `.hosts` on the Mac;
  `coilab` writes `closed.hosts` plus the project's own hosts (plus `*` and
  `*:80` when open) as the project's list on every start and every `coilab
  policy` change. The gateway reads the list on every request, so a change
  reaches a running session at once (verified: allow, remove, open, closed).
  A **sealed** project's list is its own hosts alone, usually none (a
  comment line and nothing else; the file has to exist, since the gateway
  opens a socket per list). Verified 2026-12-27 in a smoke project: closed,
  `rubygems.org` and `github.com` answer and `example.com` gets `403`;
  sealed, all three get `403`, the gateway's Anthropic side still answers,
  and a headless task (`--model haiku`) runs. Claude Code itself is refused
  `github.com` (its plugin marketplaces) and `api.anthropic.com` there, and
  works without them; a new container gets no marketplace plugins while
  its project is sealed.
- **Verified end to end** in smoke projects: a container from the new image
  and one retrofitted, an interactive session, a headless task with
  `--model haiku --effort low`, a refused host (`403`, in `coilab policy`),
  and the Mac (`host.lima.internal`) refused under an open policy as "not a
  public address".
- The monitor: nothing from the gateway's traffic (loopback). Two false
  alarms met on the way are upstream questions 29 and 31.

## Less kernel for every project (2026-12-27)

`coi/profiles/base/config.toml` sets `[security] reduce_kernel_surface =
true`, and since 2026-12-27 the stack profiles (rails, node, python, rust) do
too — they no longer merge `false` over it (a profile's `[security]` merges
over its parent's, `internal/config/merge.go`). coi then leaves
`security.nesting` and the mknod/setxattr interception off (no Docker in
the container) and sets `security.syscalls.deny` for io_uring, bpf,
userfaultfd and the keyring calls, each with `errno 1`
(`internal/container/hardening.go`). An existing container gets it at its
next start ("Reconciled docker/kernel-hardening settings to the current
config"), so the developer's stack containers harden when they're next
recreated (`coi shutdown`), not before. Checked in a reused `base` container:
Claude Code, node, python, `sudo apt-get update`, `coi-screenshot`
(Chromium), `git clone` and `npm view` work; `coi shell` reports "Docker
unavailable". The one failed unit, `console-getty.service`, fails without the
setting too. Checked in a `rails` container under the reduced kernel:
`coi-screenshot` (Chromium → a valid PNG), `systemctl start postgresql
redis-server`, real postgres DDL/DML, `redis-cli ping`, and `gem install` all
work — none of the stacks' normal work (databases, installers, browser
tests) needs the removed calls.

The stacks dropped `false` because no project here runs Docker (the rails
image has its databases built in). A project that does need Docker — nested
containers, a compose file, a test service in a container — gets its own
profile that keeps the hardening off (`reduce_kernel_surface = false`); that
profile isn't built yet, since nothing needs it.

## Git on the Mac in a worker's repository (2026-12-27)

`coilab status`, `fetch` and `push` run git on the Mac in a repository the
worker writes; the board does it at every hub start (the SessionStart hook).
coi mounts the root `.git/config`, `.git/hooks`, `.git/info/attributes` and
`.git/commondir` read-only, and the same entries of every repository it
finds below the root when a session starts (three levels deep;
`internal/session/security.go`, `expandNestedGit`: "a git dir created
during the session stays unprotected until the next launch"). So a worker
can make one during a session, with a config of its own, and add it to the
index.

Checked with git 2.50.1 on the Mac, outside `projects/`, with a marker file
as the command:

- A plain `git status` in the project runs `git status` in the nested
  repository, which runs the `clean` filter its config names for a file
  whose stat changed: the command ran. `-c core.fsmonitor=false` and
  `-c core.hooksPath=/dev/null` reach the nested run (git passes `-c` on),
  but a filter's name is the worker's choice, so no `-c` turns it off.
- With `--ignore-submodules=all`, or with `-c diff.ignoreSubmodules=all`
  alone, git doesn't enter the nested repository: the command didn't run.
  `hostgit` in `bin/coilab` sets the `-c` for every call and the board's
  `status` passes the flag too. `log`, `rev-list` and `symbolic-ref` don't
  enter one; `fetch` and `push` already had `--no-recurse-submodules`.
- A `.git/commondir` naming a directory with its own `config` works the
  same way for the root repository (git reads that config); coi's read-only
  placeholder (`./`) is what stops it.

**What a push compares with** (2026-12-27, later the same day). The first
`.github/` check in `cl push` compared the branch with
`refs/remotes/origin/<branch>`, or with its merge base with origin's default
branch. Both are read from `.git`, which the worker writes. Checked in a
smoke project with a local bare repository as origin:

- a worker commits a new workflow and runs
  `git update-ref refs/remotes/origin/<branch> HEAD`: the branch looked
  already pushed, nothing under `.github/` differed, and `cl push` sent it
  without `--ci`;
- with `git replace <commit> <another commit>` git on the Mac showed the
  other commit's files (the list in the refusal named the wrong file), while
  a push sends the real one. A grafts file (`.git/info/grafts`, still read
  by git 2.50) does the same to history.

Now: `hostgit` runs with `GIT_NO_REPLACE_OBJECTS=1` and
`GIT_GRAFT_FILE=/dev/null`, and `cl push` takes what origin has from
`state/origin/<project>`, which only `coilab` writes, from what git reported
on the Mac itself: the clone of `cl new`, the lines of
`git fetch --porcelain -v` in `cl fetch` (one per branch, with origin's
commit, whatever the local ref said), and each finished `cl push`. Origin's
default branch comes from `git ls-remote --symref` the first time (a second
connection, once per project). A branch goes without `--ci` when the id of
its `.github/` tree equals the one of origin's copy of that branch, or one
origin's default branch has had (recorded at each fetch); ids of trees are
compared, so no history is walked. The commit is resolved once and pushed
by its id, so a branch moved between the check and the push changes
nothing. Verified with the two cases above (both refused, the right file
named), a harmless branch (pushed), the default branch (refused), `--ci`
(pushed), and the same branch again (nothing to send).

Not covered: objects that lie about their own content (a hand-made pack
whose index names other ids); git on the Mac reads the worker's object
store. A clean copy of each project on the Mac, which pushes would go
through, would close that; it isn't built.

What `coilab` can't cover: plain `git` run by hand in `projects/` on the
Mac, or an editor's git integration opened on a project there. Use `cl`,
or git inside the container.

## Installation (what `setup.sh` handles)

- coi via `install.sh` from the tag in `COI_VERSION`. `setup.sh` records
  the sha256 of that installer and of the binary (`COI_INSTALL_SHA256`,
  `COI_SHA256`): the installer runs only when it matches, and the binary is
  compared on every run. A tag and a release can be changed after the fact,
  and `checksums.txt` comes from the same release as the binary.
- The installer doesn't finish Incus init on a fresh Lima VM (seen
  2026-09-29 and 2026-10-09). `setup.sh` adds the `incusbr0` network
  (`10.166.11.1/24`), the root disk on `btrfs-pool` and nic `eth0`.
- On one network (2026-10-09) the Mac's DNS returned SERVFAIL/empty for
  `pkgs.zabbly.com` (a CNAME to `cloud.zabbly.com`), so the installer
  couldn't add the Incus repo. Workaround in README: public DNS in the VM
  until the next restart.
- The `incus-admin` group works only after a VM restart.
- `git config --global` in the VM, copied from the Mac. coi seeds container
  git identity from it (the Mac's own gitconfig isn't visible; see
  "Configuration loading").
- Storage size: the installer makes the pool half the VM disk (minimum 50
  GiB, `install.sh`, `pool_size_gib`). `setup.sh` creates the VM with
  `--disk <pool + 30>` and grows the pool to disk − 30 GiB with
  `incus storage set <pool> size=`; growing a loop-backed pool in place
  worked (zfs, 50 → 60 GiB, 2026-11-09). No per-container `[limits.disk]
  size`: on btrfs it needs quota groups, which slow writes, and the shared
  pool is the bound. Claude Code updates itself in containers (native
  installer; 2.1.318 → 2.1.319 seen), so there's no `pre_launch` update.
- Images are rebuilt after a coi upgrade or a change to a profile's
  `build.sh`; `~/.coi-images-built-with` in the VM records the coi version
  and a hash of the build scripts, written only once every build has
  succeeded.
  `coi build` keeps every previous version (`coi-rails-<date>-<time>`, about
  1.5 GB each, stored twice: as a tarball in `/var/lib/incus/images` and in
  the pool). Three versions of six images filled the 67 GB disk during the
  0.16 upgrade (2026-11-09), so `setup.sh` runs
  `coi image cleanup coi-<name>- --keep 1` after building. Containers made
  from an older version keep working.
- Upgrading while sessions run (2026-11-09): the installer copies over
  `/usr/local/bin/coi`, which fails with "Text file busy" while any coi
  process runs. `setup.sh` moves the old binary aside first (running
  processes keep it) and restores it if the install fails.
- Storage pool: the installer prefers ZFS. On the first install here (0.13)
  it fell back to `btrfs-pool`, which is the containers' pool. The 0.16
  installer, run as an upgrade, installed ZFS and created an unused sparse
  `zfs-pool` (50 GiB, a few MB used); switching the default profile to it
  failed because containers use `btrfs-pool`. It's left in place: the
  installer would recreate it, and with it present it reports "already
  configured". A fresh VM got `zfs-pool` as its pool up to v0.19; since
  v0.20 the installer makes `btrfs-pool` in a Lima VM (ZFS's cache takes
  the VM's memory). This VM: containers on `zfs-pool`, an unused
  `btrfs-pool` next to it.
- coi's Sigma rules cache (`~/.coi/sigma`) can diverge from upstream, and
  `coi update patterns` (fast-forward only) then fails with "Not possible to
  fast-forward". Fixed by `git -C ~/.coi/sigma reset --hard origin/master`.
- `coi health --fix` adds the passwordless sudo rules for nft/iptables that
  network isolation needs.
- Image builds leave orphaned firewall rules; `coi clean --orphans` removes
  them.
