# coi configuration

Configuration for Claude Code sessions in code-on-incus (coi) containers on
macOS. You (Claude) run here **on the Mac**, to help the developer change this
setup or remember how to use it. `README.md` covers setup and daily use;
`docs/how-it-works.md` covers internals and verified behaviors;
`docs/upstream-questions.md` lists gaps reported to coi upstream.

## Rules

- **Nothing personal or project-specific goes into `coi/` or `home/`.** Both
  reach every container. That rules out language or style preferences, notes
  about the developer, and client names, infrastructure or secret names.
  Project conventions belong in each project's own `CLAUDE.md`. The repo must
  work for any user on any machine.
- Never create `home/.claude/CLAUDE.md`: coi seeds it into every container.
  Never commit `home/.claude-oauth-token`, and don't put a
  `home/.claude/.credentials.json` back (it goes stale; see README).
- Use coi's own mechanisms (profiles, inheritance, `COI_CONFIG`, documented
  settings). Before relying on a coi behavior, verify it in the source at the
  installed version (`coi version`): clone
  `https://github.com/coipond/coi` at that tag into a temp
  directory. Gaps go to `docs/upstream-questions.md`, not into wrappers.
- Don't read or change projects in `~/coi/projects/`; they're outside this
  session on purpose. Throwaway `~/coi/projects/smoke-*` dirs for tests are
  fine; delete them afterwards.
- `setup.sh` must stay idempotent and must not need Claude: a new user runs
  it on a fresh Mac. When a setup step changes, change it there and in the
  README's "Setup by hand" section.
- Files are in English.

## Where things live

| Mac path | In the VM | Used for |
|---|---|---|
| `coi/` | same path, read-only | `COI_CONFIG` = `coi/config.toml`; profiles from `coi/profiles/` |
| `home/` | same path, read-only | `.claude/settings.json` + `.claude.json`, copied into each container at session start; `.claude-oauth-token`, read by `env_commands` in `coi/config.toml` |
| `~/coi/projects/` | same path, rw | workspaces, mounted as `/workspace` |
| `lima.yaml` | — | VM definition. The live copy is `~/.lima/coi/lima.yaml` |
| `setup.sh` | — | sets up or repairs the VM, coi, images and 1Password's SSH agent; pins `COI_VERSION` |
| `mac/coi.sh` | — | `coi` shell function on the Mac (sourced from `~/.zshrc`, added by `setup.sh`): runs `coi` in the VM in the current folder; refuses `shell`/`run` outside `~/coi/projects` |
| `github-access.sh` | — | invites the containers' GitHub account to a repo, or removes it (README, "GitHub access") |
| `~/.ssh/coi-agent.sock` | `<VM home>/.ssh/coi-agent.sock` (`SSH_AUTH_SOCK`) | link to the SSH agent containers use: 1Password's (default), `none` (`setup.sh --no-1password`), or another agent set by hand |
| `~/.config/1Password/ssh/agent.toml` | — | limits 1Password's agent, which every container reaches, to the `coi` vault |
| `CLAUDE.md`, `README.md`, `docs/` | — | not visible to the VM or containers |

Run VM commands from the Mac: `limactl shell coi -- <cmd>`, or
`limactl shell --workdir <path> coi -- <cmd>`.

## Applying changes

| Change | How it takes effect |
|---|---|
| `coi/config.toml`, a profile's `config.toml` or `CONTEXT.md` | Read on the next `coi shell`/`coi run`; no copying. Check with `limactl shell coi -- coi profile info <name>` |
| `home/.claude/settings.json`, `home/.claude.json` | Copied at the next session start |
| A profile's `build.sh` or `[container.build]` | `limactl shell coi -- coi build --force --profile <name>` (without `--force` an existing image is kept). A change to `base` needs every stack image rebuilt after it. Existing containers keep their old image: `coi list`, then `coi shutdown <container>` (deletes it, including gems and DB) |
| New profile | `coi/profiles/<name>/config.toml` with `inherits = "base"`, its own `CONTEXT.md` (context isn't merged; repeat the "Sandbox workflow" section), `[ports]` if needed (replaces base's). Add it to README and to `ALL_STACKS` in `setup.sh`; `./setup.sh --add-stack <name>` then builds it |
| `lima.yaml` (mounts, env, CPU/RAM) | Edit the file, then apply the same change to the live VM: `limactl stop coi && limactl edit coi --set '<yq expr>' && limactl start coi`. Stopping the VM stops all containers; ask first. `limactl edit` can't `load()` files; change a provision script with `.provision[0].script \|= sub("old", "new")` |
| Claude token expired/revoked | The developer runs `claude setup-token` in their own terminal and saves it to `home/.claude-oauth-token` (README, or `./setup.sh` prompts for it when the file is missing). Not through you: the token would land in the transcript |
| GitHub key or account for containers | Done by the developer in 1Password and on GitHub, never through you. Repo access: they run `./github-access.sh grant\|revoke <account> <owner>/<repo>` (it changes GitHub, so don't run it without being asked; `show` is read-only). The key never goes on the developer's own account: that would reach all their repos |
| coi upgrade | Read the CHANGELOG between versions, change `COI_VERSION` in `setup.sh` and run `./setup.sh` (it installs, verifies the checksum and rebuilds the base images and every installed stack, i.e. every `coi-<stack>` image in the VM), update the version in README ("Setup by hand") and docs |

Before stopping the VM, or running `coi shutdown --all`, check `coi list`
for running containers. The developer may have live sessions.

## Verifying

1. `limactl shell coi -- coi profile list` (and `coi profile info <name>`)
   catches config errors.
2. Runtime check in a throwaway workspace (a container is keyed by path, so
   use one directory per profile):
   ```bash
   mkdir -p ~/coi/projects/smoke-<profile>
   limactl shell --workdir "$HOME/coi/projects/smoke-<profile>" coi -- \
     coi run --profile <profile> -- bash -c 'export SSH_AUTH_SOCK=; <checks>'
   ```
   `export SSH_AUTH_SOCK=` keeps checks from using the GitHub key: every use
   raises a 1Password prompt on the developer's Mac. Tell them before any
   check that does need it. A smoke container from an earlier run keeps its
   old image; `coi shutdown` it after an image rebuild.
3. What Claude sees (context, settings, MCP): `coi run --prompt "<diagnostic
   prompt>"`. Plain `coi run -- <cmd>` doesn't seed Claude config.
4. Clean up: `coi shutdown <container>` for the smoke containers, then
   `rm -rf ~/coi/projects/smoke-*`.

Commit and push changes once verified.
