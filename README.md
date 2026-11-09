# coi configuration

A starter kit for running Claude Code in isolated containers on a Mac, with
[Coi (Code on Incus)](https://github.com/coipond/coi):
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

- An Apple Silicon Mac. The VM takes 6 CPUs and 6 GiB RAM (`lima.yaml`). Its
  disk holds a storage pool for every project's container, 250 GiB unless
  you pick another size when `setup.sh` asks, plus 30 GiB for Ubuntu and
  the images (about 10 GiB). Both are caps: Mac disk space is used only as
  they fill.
- A Claude Pro/Max plan, for the token containers sign in with.
- For GitHub access from containers (optional, skip it with
  `./setup.sh --no-1password`): a 1Password account and a second GitHub
  account for the containers, invited to the repos you trust agents with. See
  [GitHub access](#github-access).

`setup.sh` checks and installs the rest, asking you where it must: Apple's
Command Line Tools (git), Homebrew (asks for your Mac password), your git
name and email, Lima, 1Password with its command-line tool, the GitHub CLI
signed in as you, and Claude Code (to create the token).

## Setup

```bash
xcode-select --install                         # only if git is missing; then wait for it
git clone <this repo> ~/coi/configuration      # this exact path: lima.yaml mounts it
cd ~/coi/configuration
./setup.sh
```

**Stacks** are the images projects run in, one per language: `rails`,
`node`, `rust`, `python` (`coi/profiles/`). The first run asks which to
install; the default is `rails` only. To add one later, run `./setup.sh
--add-stack node` (repeat the option for more). Every run keeps the stacks already
installed, and rebuilds all of them after a coi upgrade: a stack counts as
installed when its image (`coi-<stack>`) is in the VM. To remove one:
`limactl shell coi -- incus image delete coi-<stack>`.

Run it in a terminal: it asks for input along the way. Cloned somewhere else
(GitHub's default is a `coi-configuration` folder), it shows where it is and
where it must be, then, once you press Enter, moves itself to
`~/coi/configuration` and continues from there. Afterwards, `cd
~/coi/configuration`: the old folder is gone.
`setup.sh` takes 20–30 minutes on the first run, mostly for image builds,
which need no input. At the end it asks for the Claude token (see
[Claude token](#claude-token)), signs in the GitHub CLI and walks you through
the GitHub key in 1Password, one step at a time (see
[GitHub access](#github-access)). It ends with a list of anything still
missing. You can re-run it at any time: it skips what's done, so it also
finishes an interrupted setup. Before that list it starts a test container
from a folder in `~/coi/projects` and checks that the folder is its
`/workspace`.

To start over, `./setup.sh --reset` deletes the VM, with every container,
image and database in it, and sets it up again. It asks first. Your project
clones (on the Mac), the Claude token and 1Password stay.

If the coi installer fails with `Could not resolve host: pkgs.zabbly.com`
(where it gets Incus), your network's DNS is failing for that name; the VM
resolves through the Mac. Point the VM at public DNS until its next restart,
which `setup.sh` does right after the install, and re-run:

```bash
limactl shell coi -- sudo resolvectl dns eth0 1.1.1.1 8.8.8.8
./setup.sh
```

Before the first run, look at what you may want to change:

- `coi/config.toml`: the default profile (`rails`), Claude's model (`opus`)
  and effort (`medium`, fixed for the session), the protected branches and
  the secret masks.
- `home/.claude/settings.json`: Claude Code settings coi has no option for,
  for every container: dark theme, auto-compact off and two Ruby plugins
  (`ruby-lsp`, `rpi`). Change them to your own taste.
- `lima.yaml`: CPU and memory of the VM (`setup.sh` asks for the disk).

To give the pool more room later (it never shrinks), with no sessions
running: `limactl stop coi && limactl edit coi --disk <pool + 30> &&
limactl start coi`, then `./setup.sh` grows the pool to fit.

## Layout

| Path | What it is |
|---|---|
| `setup.sh` | Sets up or repairs the VM, coi, the images and 1Password's SSH agent; pins the coi version |
| `mac/coi.sh` | The `coi` command on the Mac: runs coi in the VM, in the current folder (see "Daily flow") |
| `github-access.sh` | Invites the containers' GitHub account to a repo, removes it, or shows its role |
| `CLAUDE.md` | Operating notes for Claude Code run in this folder on the Mac |
| `docs/` | How coi works here, verified behaviors, open upstream questions |
| `lima.yaml` | VM definition: mounts, 1Password agent socket, `COI_CONFIG`, `SSH_AUTH_SOCK` |
| `coi/config.toml` | Trusted coi config (`COI_CONFIG`): default profile, Claude token, model and effort, protected branches, SSH agent forwarding, monitoring, secret masks |
| `coi/profiles/base/` | `coi-base` image (coi-default + jq + GitHub host keys + git SSH wrapper + Claude status line) and shared settings (mise PATH, persistence, port pool); every stack image builds on it |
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

## GitHub access

Containers can fetch and push over SSH, with three layers:

| Layer | What it does |
|---|---|
| A separate GitHub account, invited only to the repos you trust agents with | the key can't reach any other repo |
| 1Password asks you (Touch ID) on every request | nothing reaches GitHub without you: each fetch, pull or push |
| coi's git hooks (`[git] protected_branches`) | refuse commits on and pushes to `main`, `master`, `staging`, `develop`, `uat` and `testing` in the container. A repo's own `core.hooksPath` (husky) gets around them; `git push --no-verify` gets around the push check |
| The context files | Claude says in one line what each fetch, pull or push does before running it, and treats the default branch (whatever its name) like the protected ones; it never force-pushes or deletes a branch. Guidance, not enforcement |

Inside an invited repo the account has the Write role: GitHub itself would
carry out a branch deletion, or a push to `main` that got past the hooks,
once you approve it. The 1Password prompt
shows only "ssh" and the key, not the repo or the operation. So while it
waits, a popup in the coi session (tmux) shows what git wants to do, e.g.
"git wants to PUSH to owner/repo, command: git push origin HEAD"; the status
line then shows whether it worked. Approve only what you expect; Deny makes
git fail cleanly. The popup is information, not protection: something in the
container could call `ssh` directly. The key is SSH only: no GitHub API (PRs,
merges, settings).

How:

- **A separate GitHub account** for the containers, because a key or token on
  your own account reaches every repo you can. Commits still carry your name
  and email (from your git config); only the push is the container account's.
- **The key lives only in 1Password** on the Mac. Lima exposes
  `~/.ssh/coi-agent.sock`, a link to 1Password's SSH agent, in the VM
  (`lima.yaml`), and coi forwards it into each container
  (`[ssh] forward_agent`). 1Password asks you on every request (Touch ID):
  each fetch, pull or push. `~/.config/1Password/ssh/agent.toml` (written by
  `setup.sh`) limits the agent to the keys in the `coi` vault, so containers
  can't ask for your personal keys.

One-time setup:

1. Create the containers' GitHub account, e.g. `<you>-coi` (GitHub allows one
   machine account per person). In an org on a paid plan it takes a seat.
2. Run `./setup.sh` in a terminal. It opens 1Password and tells you, one at a
   time, the steps only you can do in the app: sign in, set up the SSH agent
   (choose "Use Key Names", and close the `~/.ssh/config` dialog with X), set
   "Ask approval for each new" to "request", and turn on "Integrate with
   1Password CLI". Then it creates the `coi` vault and an Ed25519 key in it,
   copies the public key to the clipboard and waits until you've added it to
   the new account (signed in as that account, at
   <https://github.com/settings/ssh/new>). Last, it checks which account the
   key logs in as, and stops if it's yours.
3. Invite the account to each repo you trust agents with, as yourself
   (`gh auth login`, admin of the repo), or in the repo's Settings >
   Collaborators:

   ```bash
   ./github-access.sh grant  <account> <owner>/<repo>...
   ./github-access.sh revoke <account> <owner>/<repo>...
   ./github-access.sh show   <account> <owner>/<repo>...    # read-only
   ```

   Accept an invitation while signed in as the container account. For repos
   you don't administer (e.g. a client's), ask an admin to invite it; in an org
   on a paid plan it may take a seat. To cut off every repo at once, delete the
   key in 1Password or on the account.

Fetching public repos goes over HTTPS without the key, so it never prompts;
that includes Claude Code updating its plugin marketplaces. Pushes to
`https://github.com/` remotes are rewritten to SSH. Private repos need an SSH
remote (`git@github.com:...`) to be fetched in a container.

### Without 1Password

`./setup.sh --no-1password` points `~/.ssh/coi-agent.sock` at nothing:
containers get no key and you push from the Mac. It also works later; to
switch to 1Password afterwards, `rm ~/.ssh/coi-agent.sock && ./setup.sh`.
It doesn't touch a link you pointed at another agent yourself (below); to
cut that off, `ln -sfn none ~/.ssh/coi-agent.sock`.

To use another SSH agent (Bitwarden, Secretive, a plain `ssh-agent`), point
the link at its socket: `ln -sfn <agent socket> ~/.ssh/coi-agent.sock`.
`setup.sh` leaves such a link alone and still checks which account the key
logs in as. Containers can use every key that agent offers, so it should hold
only the containers' key, never one of your own account.

## Setup by hand

What `setup.sh` does, if you'd rather run the steps yourself:

```bash
xcode-select --install                                     # if git is missing
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"   # if brew is missing
git config --global user.name "Your Name"; git config --global user.email "you@example.com"
brew install lima gh && gh auth login -w -p ssh            # gh: as yourself; git on the Mac over SSH
curl -fsSL https://claude.ai/install.sh | bash             # Claude Code, for claude setup-token
brew install --cask 1password 1password-cli                # skip both for no GitHub access
mkdir -p ~/coi/projects ~/.config/1Password/ssh
printf '[[ssh-keys]]\nvault = "coi"\n' > ~/.config/1Password/ssh/agent.toml   # containers get only the coi vault's keys
ln -sfn "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ~/.ssh/coi-agent.sock   # or: ln -sfn none ...
echo '[ -f "$HOME/coi/configuration/mac/coi.sh" ] && . "$HOME/coi/configuration/mac/coi.sh"' >> ~/.zshrc   # the coi command on the Mac
limactl create --name coi --disk 280 ~/coi/configuration/lima.yaml   # pool size + 30 GiB
limactl start coi
limactl shell coi
```

`lima.yaml` is copied into `~/.lima/coi/lima.yaml` at create time; later
changes are applied with `limactl edit coi` (see `CLAUDE.md`).

In the VM, install coi from a release tag (the version is `COI_VERSION` in
`setup.sh`) and check the binary against `checksums.txt`; the installer
doesn't:

```bash
curl -fsSL https://raw.githubusercontent.com/coipond/coi/v0.16.0/install.sh -o install.sh
NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=v0.16.0 bash install.sh
curl -fsSL https://github.com/coipond/coi/releases/download/v0.16.0/checksums.txt | grep coi-linux-arm64
sha256sum /usr/local/bin/coi                  # must match
```

If the installer can't finish Incus init (seen on a fresh Lima VM: "Failed to
automatically find an unused IPv4 subnet"):

```bash
sudo incus network create incusbr0 ipv4.address=10.166.11.1/24 ipv4.nat=true ipv6.address=none
sudo incus profile device add default root disk pool=zfs-pool path=/      # or btrfs-pool: see `incus storage list`
sudo incus profile device add default eth0 nic network=incusbr0 name=eth0
```

The installer sizes the storage pool at half the VM disk; grow it to the
size you chose (`incus profile device get default root pool` names it):

```bash
sudo incus storage set zfs-pool size=250GiB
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

To start over, delete the VM on the Mac (`limactl delete --force coi`) and
begin again at `limactl create`. To test a session the way `setup.sh` does,
see "Verifying" in `CLAUDE.md`.

Then create the [Claude token](#claude-token) and set up
[GitHub access](#github-access).

## Daily flow

```bash
git clone git@github.com:<org>/<app>.git ~/coi/projects/<app>     # on the Mac
cd ~/coi/projects/<app>
git update-index --skip-worktree .kamal/secrets* 2>/dev/null       # masked = empty in the container; don't commit that
                                # (masks hide files, not git history: a secret ever committed is readable there)
echo ".codex/" >> .git/info/exclude                                 # coi placeholder

coi shell                       # rails (default)
coi shell --profile node        # another installed stack (./setup.sh --add-stack node adds it)
coi shell --resume              # continue; also: coi attach, coi list
close                           # end the session (not `exit`)

```

`coi` on the Mac is a shell function (`mac/coi.sh`, loaded from `~/.zshrc`
by `setup.sh`; in bash, add `. ~/coi/configuration/mac/coi.sh` to
`~/.bashrc`). It runs `limactl shell --workdir "$PWD" coi -- coi …`: coi in
the VM, in the same folder. `coi shell` and `coi run` start only from a
folder in `~/coi/projects`, the only one the VM sees; anywhere else coi
would take some other folder as the workspace. Commands like `coi list` work
from anywhere.

In the container, `git push origin HEAD` pushes the current branch after you
approve it in 1Password (`.git/config` is read-only there, so no `push -u`).
Approve only what Claude has just announced; protected branches, force pushes
and branch deletions are yours, from the Mac.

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
[CHANGELOG](https://github.com/coipond/coi/blob/master/CHANGELOG.md),
and re-run it. It installs and checks the new binary and rebuilds every
image it finds, resuming after an interruption. Existing containers keep
their old image until `coi shutdown <container>`.

## Gotchas

- coi creates empty placeholders of protected paths in the workspace on the
  host: `.claude/settings.json`, `.claude/settings.local.json`,
  `.codex/config.toml`, `.husky/`, `.vscode/`.
- Projects must be in `~/coi/projects`, the only folder of yours the VM
  sees (besides this repo's `coi/` and `home/`).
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
- For a repo you don't trust, use coi's built-in `coi shell --profile
  hardened`: coi's own image (none of the stacks here), an ephemeral
  container, no Docker and fewer kernel syscalls (`reduce_kernel_surface`),
  and `database.yml` masked. The stack profiles keep coi's default (Docker
  available).
- Never `nohup` a dev server; without a TTY watchers exit (the context files
  tell Claude to use a tmux window).
