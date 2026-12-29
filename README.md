# coilab

**Claude Code with full autonomy, one sandbox per project, on your own Mac.**

coilab is how we at [Visuality](https://www.visuality.pl) run Claude Code
locally. It is a thin layer over [coi (Code on Incus)](https://github.com/coipond/coi):
a Lima VM on the Mac runs Incus, and every project gets its own persistent
system container. Inside it Claude runs in bypass mode, without asking about
every `grep`, `bundle install` or test run, yet it sees only that project's
folder: not your home directory, not your other clients' code, not your SSH
keys or cloud credentials.

On top of that sits the **hub**: Claude Code on the Mac, in this folder. You
tell it what you want in any project; it starts a worker session in that
project's container (opened as a terminal tab you can watch and type into),
hands it the brief, shows a board of every project's state (read live from
git, never kept on the side), and fetches screenshots of what the workers
built.

```
you ──► hub (Claude on the Mac, ~/coilab)
          │  coilab start / send / wait / log / shot
          ▼
        Lima VM ──► Incus ──► container "shop"    (Claude, bypass mode, /workspace = projects/shop)
                          ├─► container "budget"  (…)
                          └─► container "…"
```

## Quick start

1. **Install once** (Apple Silicon Mac, Claude Pro/Max plan): clone this
   repo to `~/coilab` and run `./setup.sh` in a terminal. It installs and
   asks for everything it needs; it takes about 20 minutes. Details in
   [Setup](#setup).
2. **Every day, open a terminal and run `cd ~/coilab && claude`.** That is
   the hub. Talk to it in plain language, e.g. *"set up
   git@github.com:acme/shop.git and get it running on branch
   feature/checkout"* or *"in shop, fix the failing login test"*.
3. **The hub opens a new tab with the project's worker** (a Claude inside
   that project's container) and gives it the first brief. From then on
   you talk to the worker directly in that tab: answer its questions,
   review what it did, ask for more.
4. **Back in the hub, ask "where do things stand?"** at any time (or run
   `cl status`): every project's container, who started what runs in it,
   and its git state: branch, commits not yet on origin, uncommitted files,
   the last commits.
   Ask the hub for screenshots of the running app, and to push a branch or
   open a PR when the work is ready.

You never need to enter the VM or a container yourself; `cl help` lists the
commands if you want to drive things by hand.

## Why

- **Autonomy without the blast radius.** A project's agent can install
  packages, run servers, migrate its database and break its own container;
  it can't read another project, the Mac's files or your keys.
- **No network of its own, no token.** A container reaches the outside only
  through a gateway in the VM: Claude's requests get the Claude token added
  there, so an agent never holds it, and everything else gets through only
  to the hosts on the project's list. See [Network](#network-the-gateway).
- **One persistent environment per project.** Gems, node modules and the
  database stay between sessions; stacks (`rails`, `node`, `python`,
  `rust`, or `base` for projects with no code) are images built once.
- **GitHub on your terms.** Either containers have no key at all and you
  push from the Mac, or they get a separate GitHub account invited only to
  the repos you choose, with every fetch and push approved by you in
  1Password (Touch ID). See [GitHub access](#github-access).
- **Many projects at once.** Several hubs can run side by side; `cl
  status` shows what every worker is doing and what is waiting for you.

## Status

This is the setup we use every day, published as is. It assumes an Apple
Silicon Mac, a Claude Pro/Max plan and, for GitHub access from containers,
1Password. It pins a coi version (`COI_VERSION` in `setup.sh`) and is
tested against that one. `CLAUDE.md` is written for Claude, but it is plain
operating notes you can follow yourself; `docs/how-it-works.md` records the
coi and Claude Code behaviors it relies on, as verified.

## At a glance

```
~/coilab/            ← this repo; run `claude` here for the hub
├── projects/        ← one folder per project (not in git), each its own container
├── bin/coilab       ← the hub's command, `cl` in your terminal
├── coi/, home/      ← what the VM sees (read-only): coi's config, the gateway, the Claude token
├── workflow/        ← the hub's work flow: research, plan, implement, review; briefs and models
└── state/, hub/     ← coilab's task logs, the hub's own prompts and screenshots (not in git)
```

The VM sees only `coi/`, `home/` (both read-only) and `projects/`
(`lima.yaml`). You edit the configuration on the Mac.

## Requirements

- An Apple Silicon Mac. `setup.sh` gives the VM half its memory (at least
  6 GiB) and all CPUs but two. Its disk holds a storage pool for every project's container, 250 GiB unless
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
git clone git@github.com:visualitypl/coilab.git ~/coilab   # this exact path: lima.yaml mounts it
cd ~/coilab
./setup.sh
```

**Stacks** are the images projects run in, one per language: `rails`,
`node`, `rust`, `python` (`coi/profiles/`). Setup installs none of them,
only the base images: a project without code (notes, planning, calculations)
runs in `base`. `cl new` picks a project's stack from its files, and `cl`
builds that stack's image the first time a project needs it (5–10 minutes,
once). To build one ahead of time, run `./setup.sh --add-stack node` (repeat
the option for more). Every run keeps the stacks already installed, and
rebuilds all of them after a coi upgrade: a stack counts as installed when
its image (`coi-<stack>`) is in the VM. To remove one:
`limactl shell coi -- incus image delete coi-<stack>`.

Run it in a terminal: it asks for input along the way. Cloned somewhere else
(GitHub's default is a folder named after the repo), it shows where it is
and where it must be, then, once you press Enter, moves itself to
`~/coilab` and continues from there. Afterwards, `cd ~/coilab`: the old
folder is gone.
`setup.sh` takes 15–20 minutes on the first run, mostly for image builds,
which need no input. At the end it asks for the Claude token (see
[Claude token](#claude-token)), signs in the GitHub CLI and walks you through
the GitHub key in 1Password, one step at a time (see
[GitHub access](#github-access)). It ends with a list of anything still
missing. You can re-run it at any time: it skips what's done, so it also
finishes an interrupted setup. Before that list it starts a test container
from a folder in `~/coilab/projects` and checks that the folder is its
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

- `coi/config.toml`: the default profile (`base`), Claude's model (`opus`)
  and effort (`medium`, fixed for the session), the protected branches and
  the secret masks.
- `home/.claude/settings.json`: Claude Code settings coi has no option for,
  for every container: dark theme, auto-compact off, `ruby-lsp`, and
  `rpi-v2` from Visuality's plugin marketplace (research, plan, implement;
  a port of hoblin's rpi 2.1.0), pinned to a commit (the release's; a tag
  can be moved). Change them to your own taste. A project's very first
  session has no marketplace plugins yet: Claude Code installs them at the
  container's second session.
- `coi/profiles/base/config.toml`: every project gets less of the VM's
  kernel (`reduce_kernel_surface`: no Docker in the container, and the
  system calls behind most container escapes are refused). `base` and the
  stack profiles (rails, node, python, rust) all set it; the stacks' normal
  work — databases, installers, browser tests — doesn't need the removed
  calls. A project that needs Docker (nested containers, a compose file):
  give it a separate profile that turns the setting off; none is built yet,
  since no project needs one.
- `lima.yaml`: the VM (`setup.sh` sizes CPU and memory from the Mac and
  asks for the disk).

To give the pool more room later (it never shrinks), with no sessions
running: `limactl stop coi && limactl edit coi --disk <pool + 30> &&
limactl start coi`, then `./setup.sh` grows the pool to fit.

## Layout

| Path | What it is |
|---|---|
| `setup.sh` | Sets up or repairs the VM, coi, the images and 1Password's SSH agent; pins the coi version |
| `bin/coilab` | The `coilab` command (`cl`): projects, sessions and tasks (see "Working with the hub") |
| `mac/coilab.sh` | Loaded from `~/.zshrc`: `coilab` on PATH, the `cl` alias, and the `coi` command, which runs coi in the VM in the current folder |
| `.claude/settings.json` | The hub's permissions (`coilab` without prompts, but it asks before widening a project's network, before a push that changes `.github/` and before it edits the sandbox itself: `bin/`, `coi/`, `home/`, `mac/`, `setup.sh`, `lima.yaml`, its own settings; no access to `projects/`, the Claude token or `home/secrets/`, and no edits in `state/`) and the hook that shows `cl status` when a hub starts |
| `workflow/` | The hub's work flow for a piece of work (research, plan, iterate, implement, review): each step's brief, model and effort |
| `state/`, `hub/`, `projects/` | Not in git: coilab's profiles, network policies, owners, its record of what each origin has and task logs; the hub's prompt templates and screenshots; the projects |
| `github-access.sh` | Invites the containers' GitHub account to a repo, removes it, or shows its role |
| `CLAUDE.md` | Operating notes for Claude Code run in this folder on the Mac |
| `docs/` | How coi works here, verified behaviors, open upstream questions |
| `lima.yaml` | VM definition: mounts, 1Password agent socket, `COI_CONFIG`, `SSH_AUTH_SOCK` |
| `coi/config.toml` | Trusted coi config (`COI_CONFIG`): default profile, no network and the gateway's address in containers, model and effort, protected branches, SSH agent forwarding, monitoring, secret masks |
| `coi/gateway/` | The gateway, run in the VM by two services `setup.sh` installs: `coilab-gateway.py` (one socket per project, the allowed hosts), `Caddyfile` and `anthropic-proxy.sh` (Claude's requests, with the token), `anthropic.paths` (the paths of Anthropic's API that go on), `closed.hosts` (what a closed project may reach) |
| `coi/profiles/base/` | `coi-base` image (coi-default + jq + standalone pnpm + GitHub host keys + git SSH wrapper + Claude status line + the gateway relay + a headless Chromium with `coi-screenshot`, and a matching chromedriver so Selenium works on arm64) and shared settings (mise PATH, persistence, port pool); every stack image builds on it |
| `coi/profiles/rails/` | `coi-rails` image: Ruby, PostgreSQL, MongoDB, Redis, memcached, libvips, overmind; port 3000 and 4 pool ports |
| `coi/profiles/node/` | `coi-node` image: Node from coi-base, nothing added; ports 3000 and 5173 |
| `coi/profiles/rust/` | `coi-rust` image: stable toolchain via rustup |
| `coi/profiles/python/` | `coi-python` image: uv; port 8000 |
| `home/.claude/settings.json` | Claude Code settings seeded into every container (claude.ai connectors off, status line from `coi-base`) |
| `home/.claude.json` | Onboarding state and folder trust for `/workspace`, seeded into every container |
| `home/.claude-oauth-token` | Long-lived Claude token, read by the gateway in the VM and never given to a container; **not in git** |

Stack profiles use `inherits = "base"`. `[environment]` merges, while
`[ports]` and `context` replace the parent's, so each stack's `CONTEXT.md`
repeats the short "Sandbox workflow" section.

The context files describe the sandbox and the stack only. Project
conventions belong in each project's own `CLAUDE.md`.

## Claude token

Claude in the containers runs on a token from `claude setup-token`. It's
valid for one year and never rotates. It stays in the VM: the
[gateway](#network-the-gateway) adds it to Claude's requests, and a container
gets only a placeholder. The gateway doesn't start until
`home/.claude-oauth-token` exists, and sessions refuse to start without the
gateway. `setup.sh` asks you to paste the token. To create or replace it by
hand, in your own terminal on the Mac:

```bash
claude setup-token        # opens the browser, prints the token; copy it
pbpaste > ~/coilab/home/.claude-oauth-token
chmod 600 ~/coilab/home/.claude-oauth-token
cl gateway restart        # the gateway reads the token when it starts
```

The file's date (`ls -l home/.claude-oauth-token`, or `./setup.sh`) tells you
when it was created. Renew it before a year passes, or sooner if it's revoked
(signing out all sessions, losing the plan seat) or leaked. Don't seed a
`home/.claude/.credentials.json` copied from the Keychain: its refresh token
rotates whenever the Mac refreshes, which kills the copy within hours.

## Network: the gateway

A container has no network of its own: no internet, no DNS, no port of the
VM. Its one way out is a Unix socket of the **gateway**, two services in the
VM (`coi/gateway/`), which coi forwards into the container. Each project has
its own socket, so the gateway knows which project is asking and a container
can't pass for another one.

- **Claude.** Claude's requests go to the gateway, which adds the Claude
  token and sends them on to Anthropic. The container holds a placeholder,
  so an agent can neither read the token nor send it anywhere, and it can't
  talk to Anthropic with someone else's account. Only the paths Claude Code
  needs go on (`coi/gateway/anthropic.paths`: the conversation and its
  token counts); the token would open the account's other endpoints too.
  Every request is checked and logged, one per connection.
- **Everything else** (git, package managers, curl) uses the same socket as
  an HTTP proxy (`HTTPS_PROXY` and `HTTP_PROXY` are set in every container)
  and gets through only to the hosts on the project's list:

  ```bash
  cl policy <project>                      # the list, and what was refused in the last day
  cl policy <project> allow <host>...      # one more host for this project (*.example.com: subdomains)
  cl policy <project> remove <host>...
  cl policy <project> open                 # every public host, logged
  cl policy <project> closed               # back to the default
  cl policy <project> sealed               # Claude only
  ```

  A project is **closed** unless you change it: it reaches what installing
  dependencies needs (`coi/gateway/closed.hosts`: GitHub, the npm, RubyGems,
  PyPI and crates.io registries, mise, Playwright's browsers, Ubuntu's
  packages). A **sealed** project reaches Claude and nothing else (plus the
  hosts you `allow` it): for a project that installs nothing, such as notes
  or private documents, where the registries and GitHub would only be ways
  to send files out. In a sealed project `mise install`, `apt-get`, package
  installs and Claude Code's plugin and update downloads are refused; set it
  to `closed` for the time they are needed. A change applies at once, also
  to a running session. The board (`cl status`) marks open and sealed
  projects.
- **Only public addresses**, whatever the list says: the gateway resolves the
  name itself and never connects to the VM, the Mac, another container or
  your LAN.

The hub asks you before it widens a project's network: opening it, allowing
a host, or taking it from sealed back to closed (`.claude/settings.json`).
A worker that is refused a host is told to name it and stop, not to look
for another way.

What this doesn't do:

- The closed list has GitHub and the package registries on it, and those
  accept uploads from anyone with an account of their own. The gateway
  doesn't look inside TLS, so an agent that is set on it can still send a
  project's files out that way. What the list stops is everything else:
  arbitrary servers, paste sites, a tunnel to the Anthropic API with another
  account. A sealed project has none of those hosts.
- Anthropic's API can itself reach out for a request: fetch a page, connect
  to a remote MCP server (tools that run on Anthropic's side, like
  WebSearch). The gateway doesn't read request bodies, so it can't refuse
  those. A plain request from a container is turned down by Anthropic (the
  token is for Claude Code); whether one made to look like Claude Code's
  gets through wasn't tested. Treat it as a possible way out of a closed or
  sealed project.
- Claude Code's WebFetch works only in an open project: it first asks
  `api.anthropic.com` about the page's domain, directly, and a closed
  project has no tunnel to it on purpose. WebSearch works everywhere (it
  runs on Anthropic's side).
- A program that ignores the proxy variables reaches nothing.
- `cl gateway` shows whether the gateway runs. While it's down, sessions
  reach nothing, not even Claude; `./setup.sh` starts it.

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
  can't ask for your personal keys. `setup.sh` refuses to connect containers
  to 1Password while that file names anything beyond the `coi` vault (another
  vault, a key or an `item`): the agent reaches every container, so a stray
  entry would be a key they could use. Fix the file to only
  `[[ssh-keys]]` / `vault = "coi"`, or remove it and let setup rewrite it.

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
containers get no key at all. Workers commit, and GitHub is reached from the
Mac only: `cl fetch <project>` and `cl push <project> [<branch>]` (or the
hub, with the same commands) run git in the project's folder with your own
SSH setup. `cl push` sends feature branches only, never forced, and runs
nothing from the repository (no hooks). A branch whose `.github/`
(workflows and their actions: what GitHub runs for the repository, with its
secrets, as soon as the branch arrives) is one origin doesn't have yet is
refused with the list of files; `cl push <project> <branch> --ci` sends it
once you've read the change. What origin has is not read from the project's
`.git` (the worker writes there, remote-tracking refs included): `cl` keeps
its own record in `state/origin/<project>`, written by `cl new` from the
clone, by every `cl fetch` from git's output, and by every finished
`cl push`. A project cloned before this record existed needs one
`cl fetch <project>` first; `cl push` says so.
That covers the workflow files only: code a workflow already runs on a push
(tests, build scripts) runs as the worker wrote it, so keep secrets out of
workflows that run on feature branches. It also works later; to
switch to 1Password afterwards, `rm ~/.ssh/coi-agent.sock && ./setup.sh`.

To keep your approval on every fetch and push in this mode, keep your own
GitHub key in 1Password instead of in `~/.ssh`: create it there, add it to
your GitHub account, list it in `~/.config/1Password/ssh/agent.toml`, and
pin `github.com` to it in `~/.ssh/config` (`IdentityAgent` = 1Password's
socket, `IdentityFile` = the key's public half, `IdentitiesOnly yes`). Do
this only with the link at `none`: containers can use every key of an agent
they reach. A key file left in `~/.ssh` that GitHub still accepts, and the
GitHub CLI's token, work without approval.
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
mkdir -p ~/coilab/projects ~/.config/1Password/ssh
printf '[[ssh-keys]]\nvault = "coi"\n' > ~/.config/1Password/ssh/agent.toml   # only the coi vault's keys; setup refuses to link 1Password if this names anything more
ln -sfn "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ~/.ssh/coi-agent.sock   # or: ln -sfn none ...
echo '[ -f "$HOME/coilab/mac/coilab.sh" ] && . "$HOME/coilab/mac/coilab.sh"' >> ~/.zshrc   # coilab, cl, coi on the Mac
limactl create --name coi --cpus 8 --memory 12 --disk 280 ~/coilab/lima.yaml   # all CPUs but 2, half the RAM (GiB), pool size + 30 GiB
limactl start coi
limactl shell coi
```

`lima.yaml` is copied into `~/.lima/coi/lima.yaml` at create time; later
changes are applied with `limactl edit coi` (see `CLAUDE.md`).

In the VM, install coi from a release tag (the version is `COI_VERSION` in
`setup.sh`). `setup.sh` records the sha256 of that version's installer and
binary next to it (`COI_INSTALL_SHA256`, `COI_SHA256`), so a tag or release
changed later isn't installed; check both the same way:

```bash
curl -fsSL https://raw.githubusercontent.com/coipond/coi/v0.20.0/install.sh -o install.sh
sha256sum install.sh                          # must be COI_INSTALL_SHA256 in setup.sh
NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=v0.20.0 bash install.sh
sha256sum /usr/local/bin/coi                  # must be COI_SHA256 in setup.sh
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
coi build --profile rails    # optional: a stack (rails / node / rust / python); cl builds it on first use
coi health
```

The gateway (see [Network](#network-the-gateway)), also in the VM. Caddy's
own service is masked before the install, so it never serves on port 80:

```bash
sudo systemctl mask caddy.service
sudo apt-get install -y caddy
sudo install -d -o "$USER" -g "$USER" -m 700 /etc/coilab-gateway /etc/coilab-gateway/policies
```

Then two units in `/etc/systemd/system/`, `coilab-anthropic.service` and
`coilab-gateway.service`: copy them from the "Gateway" step of `setup.sh`
(they name your VM user and this folder's path), and

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now coilab-anthropic.service coilab-gateway.service   # needs the Claude token (below)
```

To start over, delete the VM on the Mac (`limactl delete --force coi`) and
begin again at `limactl create`. To test a session the way `setup.sh` does,
see "Verifying" in `CLAUDE.md`.

Then create the [Claude token](#claude-token) and set up
[GitHub access](#github-access).

## Working with the hub

```bash
cd ~/coilab && claude           # the hub: tell it what to do, in any project
```

The hub is Claude on the Mac, in this folder. It doesn't work in projects
itself: it runs `coilab` to start a project's session, give it work, wait for
it and read what it did. `.claude/settings.json` lets it run `coilab` without
asking you and keeps it out of `projects/`; `CLAUDE.md` tells it how to work.
Two ways to hand out work:

- **Task**: `coilab task <project> "<prompt>"` runs Claude headless
  (`claude -p`) in the project's container, in the background. Nobody is
  asked anything; the final answer lands in `state/runs/`. For work with a
  clear end.
- **Session**: `coilab start <project>`, then `send` / `wait` / `read` /
  `log` (`read` shows the screen, `log` the full text of the last turns). An
  interactive Claude in the container's tmux, for planning and anything
  with questions. `start` opens it attached on your screen (in iTerm2 a
  new tab of the window the hub runs in, even when another window is in front, in Terminal a new window; `--no-window`
  or `COILAB_WINDOW=0` turns that off): you see what the hub and the
  worker say, can type yourself, and see what git is doing when 1Password
  asks for the GitHub key. The first time, macOS asks whether your
  terminal may control itself. Closing the tab or Ctrl-b d only detaches;
  `cl attach <project>` attaches again from any terminal, and `cl window
  <project>` opens a new attached tab. You and the hub share one input
  line.

**Model and effort.** Both come from `coi/config.toml` (`opus`,
`medium`). `--model` (`opus`, `fable`, `sonnet`, `haiku` or a full model
id) and `--effort` (`low` to `max`) on `start` or `task` change them for
that run: `cl start shop --model fable --effort high`. Tell the hub
("start it with Fable") and it passes them on. `coilab` writes a profile
that inherits the project's and sets only these two (in the VM, under
`~/.coi/profiles/`), so the container stays the same. In a running
session `/model` switches the model; the effort stays fixed until the
next session.

By default the hub uses sessions with a tab: it sends the first brief,
and from then on you talk to the worker in its tab yourself. Say "no
window" or "as a task" when you want otherwise for a piece of work.

The hub keeps no notes on projects: a project's state is its git (branch,
commit titles, what is uncommitted or not on origin) and what the project
documents itself, so it stays right however you work on it, through the
hub, in a worker's tab or by hand. `cl status` reads it live, with each
project's container and who started what runs in it (`this hub`, `another
hub`, or `you`; several hubs can run at once, one per terminal window). You
see it when you start a hub; `cl status --watch` in a spare terminal window
keeps it on screen, redrawn every 5 seconds. Commit titles can give away
what a project holds (a personal budget, say), and the board lands in the
hub's transcript: `cl private <name>` hides that project's commit titles
from it (`cl private <name> off` shows them again).

The board also says when the VM needs a restart: Ubuntu installs security
updates in it by itself, but a new kernel runs only after one, and that
kernel is what keeps containers apart. With no session running: `limactl
stop coi && limactl start coi`.

On the Mac, run git in a project through `cl` (`status`, `fetch`, `push`),
not plain `git` in `projects/`: a worker writes that repository, and git
runs what a repository nested in it names in its own config. `cl` never
enters one (`docs/how-it-works.md`, "Git on the Mac in a worker's
repository").

**Screenshots.** Every container has a headless Chromium and
`coi-screenshot <url or /path> [<file.png>]`, so a worker can look at the
page it built. To see it yourself: `cl shot <project> /some/path` takes a
screenshot of the app running in the container, copies it to
`hub/shots/<project>/` and opens it; `cl shot <project> /tmp/coi-shots/x.png`
fetches one the worker took (it writes a short Playwright script for pages
behind a sign-in).

The same commands, by hand (`cl` = `coilab`; `cl help` lists all):

```bash
cl new shop git@github.com:<org>/shop.git   # clone into projects/shop; has a Gemfile: profile rails
cl new budget                   # no code: an empty folder (git init), profile base
cl new notes                    # a folder you put in projects/ yourself: adopted as it is
cl ls                           # projects, profile, state
cl shell shop                   # interactive session in this terminal (start or attach)
close                           # in the session: end it (not `exit`); Ctrl-b d detaches
cl task budget "Summarize the expenses in data/ by month into report.md"
cl runs; cl result <run-id>
```

Each project has one persistent container (its packages, gems and database
stay between sessions) and runs a session or a task at a time. For parallel
work on one codebase, clone it twice under different names.

`cl new` takes the profile from the files in the project's top folder:
`Gemfile` means `rails`, `Cargo.toml` `rust`, `pyproject.toml` or
`requirements.txt` `python`, `package.json` `node`, and anything else
`base`; `--profile <p>` overrides it. A folder dropped into `projects/`
without `cl new` gets the same treatment at its first start. When the
profile's image isn't in the VM yet, `cl shell`, `cl start` and `cl task`
build it first. `cl new` also
does the clone chores: it keeps coi's `.codex/` placeholder and `thoughts/`
(the rpi plugin's local research and plans, which never go into git) out of
git through `.git/info/exclude`, again at every `shell`, `start` and `task`
(a file already committed stays tracked until the project removes it), and
marks `.kamal/secrets*` skip-worktree, since masked files are empty in the
container (masks hide files, not git history: a secret ever committed is
readable there). A project's profile picks its image when its container is
first created; see "Gotchas".

A project's own secrets (an API key its `.env` would hold, which the masks
hide from the container) go in `home/secrets/<project>.env` on the Mac, as
`NAME=value` lines; the folder is not in git and never reaches a container
as a file, e.g. `home/secrets/shop.env` with `STRIPE_API_KEY=...`. That is
all: `cl start` and `cl task` give each variable in the file to that
project's container only, as an environment variable. `coilab` reads only
the names; each value is read from the file in the VM when the session or
task starts, so restart a running session to pick up a change. Plain
`coi shell` and `coi run` don't add them.

`coi` on the Mac is a shell function (`mac/coilab.sh`, loaded from `~/.zshrc`
by `setup.sh`; in bash, add `. ~/coilab/mac/coilab.sh` to `~/.bashrc`). It
runs `limactl shell --workdir "$PWD" coi -- coi …`: coi in the VM, in the
same folder. `coi shell` and `coi run` start only from a folder in
`~/coilab/projects`, the only one the VM sees; anywhere else coi would take
some other folder as the workspace. Commands like `coi list` work from
anywhere. `cl` covers the daily flow; `coi` is there for the rest.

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

Or ask the hub (`claude` in `~/coilab`) for the change; it follows the same
notes. Nothing in the repo root is seeded into containers.

To upgrade coi, change `COI_VERSION` in `setup.sh` after reading the
[CHANGELOG](https://github.com/coipond/coi/blob/master/CHANGELOG.md),
replace `COI_INSTALL_SHA256` (sha256 of `install.sh` at the new tag) and
`COI_SHA256` (the `coi-linux-arm64` line of the release's `checksums.txt`),
and re-run it. It installs and checks the new binary and rebuilds every
image it finds, resuming after an interruption (it rebuilds them too when a
profile's `build.sh` changes). Existing containers keep
their old image until `coi shutdown <container>`.

## Gotchas

- coi creates empty placeholders of protected paths in the workspace on the
  host: `.claude/settings.json`, `.claude/settings.local.json`,
  `.codex/config.toml`, `.husky/`, `.vscode/`.
- Projects must be in `~/coilab/projects`, the only folder of yours the VM
  sees (besides this repo's `coi/` and `home/`).
- Symlinks and `git worktree` don't work for projects: their targets / `.git`
  live outside the mount. Use a real clone.
- A container is keyed by the workspace path. Moving a project folder means a
  new container (fresh gems/DB) and no `--resume` history.
- The container is keyed by path, not profile, and its image is fixed when
  it's created. To move a project to another stack profile, `coi shutdown
  <container>` first (it deletes the container).
- A project can't select its profile: `.coi/config.toml` in a repo is
  untrusted and the default-profile selector is ignored there. `cl new
  --profile` records it in `state/profiles/<project>` and `cl` passes it on;
  with plain `coi`, pass `--profile` yourself.
- iOS apps can't be built in the sandbox: Xcode runs only on macOS. A mobile
  app's backend and JS code can; Android builds are untested here (Google
  ships the Android SDK tools for x86-64 Linux, the VM is arm64).
- coi's built-in `default` and `hardened` profiles don't work here: their
  image has no gateway relay, so a session in it reaches nothing, not even
  Claude. A repo you don't trust runs like any other project: closed
  network, no token in the container.
- With plain `coi shell` / `coi run` in a project folder, the `coi` command
  of `mac/coilab.sh` passes the project's generated profile (the one with
  its gateway socket). Called another way (`limactl shell ... coi`), pass
  `--profile "$(coilab profile <project>)"` yourself.
- A container made before the gateway keeps working: `cl` adds the relay to
  it at its next start. git over SSH and Docker pulls in such a container
  need the new image (`coi shutdown <container>` deletes it, with its gems
  and database; the next start makes a new one).
- Never `nohup` a dev server; without a TTY watchers exit (the context files
  tell Claude to use a tmux window).

## License

MIT, see [LICENSE](LICENSE). coi, Lima, Incus and Claude Code are separate
projects under their own licenses.
