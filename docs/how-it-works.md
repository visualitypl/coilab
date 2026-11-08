# How coi works in this setup

Verified against coi v0.13.0 (source + experiments, 2026-09-29 – 2026-10-04).
Code references are paths in https://github.com/mensfeld/code-on-incus at that tag.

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
    (here: `CLAUDE_CODE_OAUTH_TOKEN`)
  - appends coi's sandbox context and the profile `CONTEXT.md` to `~/.claude/CLAUDE.md`
  - per-container nftables, port proxies, a monitor that auto-pauses/kills
    on suspicious activity
  - runs tmux with `claude --permission-mode bypassPermissions`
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
- `[defaults.env_commands]` (`internal/cli/env_commands.go`, used by both
  `coi shell` and `coi run` via `buildContainerEnv`): each command runs with
  `sh -c` in the VM at session start, and its trimmed stdout becomes an env
  var. A failing command aborts the launch. Trusted config only.

## Isolation between projects (verified 2026-09-29)

- **Files**: a container sees only its `/workspace` (plus masks and
  placeholders). Not `~/coi`, not other projects, not this configuration.
- **Network** (`restricted`, the default):
  - the only allowed destination is the VM gateway `10.166.11.1` (DNS)
  - `10.0.0.0/8` (other containers), `172.16/12`, `192.168/16` and
    `169.254/16` are rejected
  - IP/ARP anti-spoofing on the veth
  - the internet is open
- **Shared**: the VM kernel, the same Claude token (env var per container),
  and the conversation history of all projects in the VM.

## Claude in coi vs Claude on the Mac

- **Prompt**: coi injects ~6 KB into `~/.claude/CLAUDE.md` ("COI Sandbox
  Context": full autonomy, don't ask for confirmation, environment table,
  ports, limitations), plus the profile `CONTEXT.md`. A copy is in
  `~/SANDBOX_CONTEXT.md`.
- **Permissions**: `bypassPermissions`. Managed settings
  (`/etc/claude-code/managed-settings.json`) set `disableAutoMode` and
  `includeCoAuthoredBy: false`, and a git hook strips AI attribution from
  commits.
- **Not present**: the Mac's auto-memory, personal skills, plugins beyond the
  ones in `home/.claude/settings.json`, MCP servers, claude.ai connectors
  (`disableClaudeAiConnectors`), statusline, Remote Control. Anthropic's
  built-in `anthropic-skills:*` stay.

## Verified behaviors and fixes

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
  its native binary is never installed. `coi-node` switches to mise's
  standalone `pnpm`.
- **`secret_paths`** are `filepath.Glob` patterns relative to the workspace
  root, with no recursion (`internal/session/secret_masks.go`), so nested
  paths are listed explicitly. The `hardened` preset masks `database.yml`,
  which breaks Rails.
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
  `CLAUDE_CODE_OAUTH_TOKEN`. Verified with no `.credentials.json` in the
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

## Installation (what `setup.sh` handles)

- coi via `install.sh` from the tag in `COI_VERSION`. The installer doesn't
  check `checksums.txt`, so `setup.sh` compares the binary's sha256 itself.
- The installer doesn't finish Incus init on a fresh Lima VM (seen
  2026-09-29 and 2026-10-09). `setup.sh` adds the `incusbr0` network
  (`10.166.11.1/24`), the root disk on `btrfs-pool` and nic `eth0`.
- On one network (2026-10-09) the Mac's DNS returned SERVFAIL/empty for
  `pkgs.zabbly.com` (a CNAME to `cloud.zabbly.com`), so the installer
  couldn't add the Incus repo. Workaround in README: public DNS in the VM
  until the next restart.
- The `incus-admin` group works only after a VM restart.
- `git config --global` in the VM, copied from the Mac. coi seeds container
  git identity from it.
- `coi health --fix` adds the passwordless sudo rules for nft/iptables that
  network isolation needs.
- Image builds leave orphaned firewall rules; `coi clean --orphans` removes
  them.
