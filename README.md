# coi configuration

Configuration for running Claude Code sessions in isolated containers with
[code-on-incus](https://github.com/mensfeld/code-on-incus) (coi) on macOS:
Lima VM → Incus → one system container per project.

```
~/coi/
├── configuration/   ← this repo
└── projects/        ← project clones, one per folder
```

The VM sees only `configuration/coi`, `configuration/home` (both read-only)
and `projects/` (`lima.yaml`). Edit the configuration on the Mac.

## Layout

| Path | What it is |
|---|---|
| `CLAUDE.md` | Operating notes for Claude Code run in this folder on the Mac |
| `docs/` | How coi works here, verified behaviors, open upstream questions |
| `lima.yaml` | VM definition: mounts, `COI_CONFIG` |
| `coi/config.toml` | Trusted coi config (`COI_CONFIG`): default profile, monitoring, secret masks |
| `coi/profiles/base/` | `coi-base` image (coi-default + jq + Claude status line) and shared settings (mise PATH, persistence, port pool); every stack image builds on it |
| `coi/profiles/rails/` | `coi-rails` image: Ruby, PostgreSQL, Redis, libvips; port 3000 |
| `coi/profiles/node/` | `coi-node` image: standalone pnpm; ports 3000 and 5173 |
| `coi/profiles/rust/` | `coi-rust` image: stable toolchain via rustup |
| `coi/profiles/python/` | `coi-python` image: uv; port 8000 |
| `home/.claude/settings.json` | Claude Code settings seeded into every container (claude.ai connectors off, status line from `coi-base`) |
| `home/.claude.json` | Onboarding state and folder trust for `/workspace`, seeded into every container |
| `home/.claude-oauth-token` | Long-lived Claude token, injected as `CLAUDE_CODE_OAUTH_TOKEN`; **not in git** |

Stack profiles use `inherits = "base"`. `[environment]` merges, while
`[ports]` and `context` replace the parent's, so each stack's `CONTEXT.md`
repeats the short "Sandbox workflow" section.

The context files describe the sandbox and the stack only. Project
conventions belong in each project's own `CLAUDE.md`.

## New machine

```bash
brew install lima
git clone <this repo> ~/coi/configuration
mkdir -p ~/coi/projects
```

Change the `COI_CONFIG` path in `lima.yaml` to your Mac user's home.
`lima.yaml` is copied into `~/.lima/coi/lima.yaml` at create time; later
changes are applied with `limactl edit coi` (see `CLAUDE.md`).

```bash
limactl create --name coi ~/coi/configuration/lima.yaml
limactl start coi
limactl shell coi
```

In the VM, install coi from a release tag and check the binary against
`checksums.txt`:

```bash
curl -fsSL https://raw.githubusercontent.com/mensfeld/code-on-incus/v0.13.0/install.sh -o install.sh
NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=v0.13.0 bash install.sh
```

If the installer can't finish Incus init (seen on a fresh Lima VM: "Failed to
automatically find an unused IPv4 subnet"):

```bash
incus network create incusbr0 ipv4.address=10.166.11.1/24 ipv4.nat=true ipv6.address=none
incus profile device add default root disk pool=btrfs-pool path=/
incus profile device add default eth0 nic network=incusbr0 name=eth0
```

Restart the VM so the `incus-admin` group applies. Then:

```bash
git config --global user.name "…" && git config --global user.email "…"   # coi seeds commits from this
coi build
coi build --profile base     # first: the stack images build on coi-base
coi build --profile rails    # and node / rust / python as needed
coi health
```

Claude token (on the Mac, in your own terminal). `claude setup-token` makes a
token that's valid for one year and never rotates. Sessions refuse to start
until the file exists:

```bash
claude setup-token        # opens the browser, prints the token; copy it
pbpaste > ~/coi/configuration/home/.claude-oauth-token
chmod 600 ~/coi/configuration/home/.claude-oauth-token
```

Current token created 2026-10-05; renew by ~2026-10 next year, or sooner if it's
revoked (signing out all sessions, losing the plan seat) or leaked. Don't seed
a `home/.claude/.credentials.json` copied from the Keychain: its refresh token
rotates whenever the Mac refreshes, which kills the copy within hours.

## Daily flow

```bash
git clone git@github.com:<org>/<app>.git ~/coi/projects/<app>     # on the Mac
cd ~/coi/projects/<app>
git update-index --skip-worktree .kamal/secrets* 2>/dev/null       # masked = empty in the container; don't commit that
echo ".codex/" >> .git/info/exclude                                 # coi placeholder

limactl shell coi               # opens in the same path in the VM (falls back to the VM home outside projects/)
                                # from elsewhere: limactl shell --workdir /Users/you/coi/projects/<app> coi
coi shell                       # rails (default); in one step: limactl shell coi coi shell
coi shell --profile node        # or rust / python / base
coi shell --resume              # continue; also: coi attach, coi list
close                           # end the session (not `exit`)

cd ~/coi/projects/<app> && git push                                 # from the Mac; no keys in the container
```

The app is reachable at `http://localhost:<port>`; the ports are listed in `coi list`.

## Changing the configuration

Run `claude` in `~/coi/configuration` on the Mac. That session sees only this
repo (not `projects/`), and `CLAUDE.md` tells it how to apply each kind of
change. Nothing in the repo root is seeded into containers.

## Gotchas

- coi creates empty placeholders of protected paths in the workspace on the
  host: `.claude/settings.json`, `.claude/settings.local.json`,
  `.codex/config.toml`, `.husky/`, `.vscode/`.
- Symlinks and `git worktree` don't work for projects: their targets / `.git`
  live outside the mount. Use a real clone.
- A container is keyed by the workspace path. Moving a project folder means a
  new container (fresh gems/DB) and no `--resume` history.
- The container is keyed by path, not profile, and its image is fixed when
  it's created. To move a project to another stack profile, `coi shutdown
  <container>` first (it deletes the container).
- A project can't select its profile: `.coi/config.toml` in a repo is
  untrusted and the default-profile selector is ignored there. Pass
  `--profile` explicitly.
- Never `nohup` a dev server; without a TTY watchers exit (the context files
  tell Claude to use a tmux window).
