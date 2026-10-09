# coi configuration

A starter kit for running Claude Code in isolated containers on a Mac, with
[code-on-incus](https://github.com/mensfeld/code-on-incus) (coi):
Lima VM → Incus → one system container per project. Claude runs there with
full autonomy, but sees only that project's folder.

```
~/coi/
├── configuration/   ← this repo
└── projects/        ← project clones, one per folder
```

The VM sees only `configuration/coi`, `configuration/home` (both read-only)
and `projects/` (`lima.yaml`). You edit the configuration on the Mac.

## Requirements

- An Apple Silicon Mac. The VM takes 6 CPUs, 6 GiB RAM and up to 70 GiB of
  disk (`lima.yaml`), and the images take about 8 GiB.
- [Homebrew](https://brew.sh), or [Lima](https://lima-vm.io) installed
  some other way.
- A Claude Pro/Max plan and Claude Code on the Mac, once, to create the
  session token (`claude setup-token`).
- `git config --global user.name` and `user.email` set on the Mac. coi uses
  them for commits made in containers.

## Setup

```bash
git clone <this repo> ~/coi/configuration      # this exact path: lima.yaml mounts it
cd ~/coi/configuration
./setup.sh                                     # or: ./setup.sh rails node  (only these stacks)
```

`setup.sh` takes 20–30 minutes on the first run, mostly for image builds. It
asks for the Claude token at the end (see [Claude token](#claude-token)).
You can re-run it at any time: it skips what's done, so it also finishes an
interrupted setup.

If the coi installer fails with `Could not resolve host: pkgs.zabbly.com`
(where it gets Incus), your network's DNS is failing for that name; the VM
resolves through the Mac. Point the VM at public DNS until its next restart,
which `setup.sh` does right after the install, and re-run:

```bash
limactl shell coi -- sudo resolvectl dns eth0 1.1.1.1 8.8.8.8
./setup.sh
```

Before the first run, look at what you may want to change:

- `home/.claude/settings.json`: Claude Code settings for every container.
  It ships with model `opus`, effort `medium`, dark theme, auto-compact off and
  two Ruby plugins (`ruby-lsp`, `rpi`). Change them to your own taste.
- `lima.yaml`: CPU, memory and disk of the VM.
- `coi/config.toml`: the default profile (`rails`) and the secret masks.

## Layout

| Path | What it is |
|---|---|
| `setup.sh` | Sets up or repairs the VM, coi and the images; pins the coi version |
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

## Claude token

Containers authenticate with a token from `claude setup-token`. It's valid
for one year and never rotates. Sessions refuse to start until
`home/.claude-oauth-token` exists. `setup.sh` asks you to paste it. To create
or replace it by hand, in your own terminal on the Mac:

```bash
claude setup-token        # opens the browser, prints the token; copy it
pbpaste > ~/coi/configuration/home/.claude-oauth-token
chmod 600 ~/coi/configuration/home/.claude-oauth-token
```

The file's date (`ls -l home/.claude-oauth-token`, or `./setup.sh`) tells you
when it was created. Renew it before a year passes, or sooner if it's revoked
(signing out all sessions, losing the plan seat) or leaked. Don't seed a
`home/.claude/.credentials.json` copied from the Keychain: its refresh token
rotates whenever the Mac refreshes, which kills the copy within hours.

## Setup by hand

What `setup.sh` does, if you'd rather run the steps yourself:

```bash
brew install lima
mkdir -p ~/coi/projects
limactl create --name coi ~/coi/configuration/lima.yaml
limactl start coi
limactl shell coi
```

`lima.yaml` is copied into `~/.lima/coi/lima.yaml` at create time; later
changes are applied with `limactl edit coi` (see `CLAUDE.md`).

In the VM, install coi from a release tag (the version is `COI_VERSION` in
`setup.sh`) and check the binary against `checksums.txt`; the installer
doesn't:

```bash
curl -fsSL https://raw.githubusercontent.com/mensfeld/code-on-incus/v0.13.0/install.sh -o install.sh
NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=v0.13.0 bash install.sh
curl -fsSL https://github.com/mensfeld/code-on-incus/releases/download/v0.13.0/checksums.txt | grep coi-linux-arm64
sha256sum /usr/local/bin/coi                  # must match
```

If the installer can't finish Incus init (seen on a fresh Lima VM: "Failed to
automatically find an unused IPv4 subnet"):

```bash
sudo incus network create incusbr0 ipv4.address=10.166.11.1/24 ipv4.nat=true ipv6.address=none
sudo incus profile device add default root disk pool=btrfs-pool path=/
sudo incus profile device add default eth0 nic network=incusbr0 name=eth0
```

Restart the VM (`limactl stop coi && limactl start coi` on the Mac) so the
`incus-admin` group applies. Then, in the VM:

```bash
git config --global user.name "…" && git config --global user.email "…"   # coi seeds commits from this
coi health --fix             # sudo rules for network isolation
coi build
coi build --profile base     # first: the stack images build on coi-base
coi build --profile rails    # and node / rust / python as needed
coi health
```

Then create the [Claude token](#claude-token).

## Daily flow

```bash
git clone git@github.com:<org>/<app>.git ~/coi/projects/<app>     # on the Mac
cd ~/coi/projects/<app>
git update-index --skip-worktree .kamal/secrets* 2>/dev/null       # masked = empty in the container; don't commit that
echo ".codex/" >> .git/info/exclude                                 # coi placeholder

limactl shell coi               # opens in the same path in the VM (falls back to the VM home outside projects/)
                                # from elsewhere: limactl shell --workdir "$HOME/coi/projects/<app>" coi
coi shell                       # rails (default); in one step: limactl shell coi coi shell
coi shell --profile node        # or rust / python / base
coi shell --resume              # continue; also: coi attach, coi list
close                           # end the session (not `exit`)

cd ~/coi/projects/<app> && git push                                 # from the Mac; no keys in the container
```

The app is reachable at `http://localhost:<port>`; the ports are listed in `coi list`.

## Changing the configuration

Edit the files on the Mac. `CLAUDE.md` has a table of how each kind of change
takes effect (some apply at the next session, image changes need a rebuild,
VM changes need `limactl edit`) and how to verify it. Despite the name, it's
plain instructions you can follow yourself.

Or run `claude` in `~/coi/configuration` on the Mac and ask for the change.
That session sees only this repo (not `projects/`) and follows the same
notes. Nothing in the repo root is seeded into containers.

To upgrade coi, change `COI_VERSION` in `setup.sh` after reading the
[CHANGELOG](https://github.com/mensfeld/code-on-incus/blob/master/CHANGELOG.md),
and re-run it. It installs and checks the new binary and rebuilds the images.
Existing containers keep their old image until `coi shutdown <container>`.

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
