# Open questions for coi upstream

Gaps found while setting this up on coi v0.13.0. Workarounds in this repo
are noted; the canonical answer belongs to the coi author.

1. **Whole Mac `~` mounted read-write into the VM** is the documented setup
   (Colima default, `scripts/lima-coi.yaml`). A container escape (shared VM
   kernel) then reaches `~/.ssh`, `~/.aws`, everything. Why not a narrower
   mount? *Here: only `configuration/coi`, `configuration/home` (ro) and
   `projects/`.*
2. **OAuth token as plain text in `.credentials.json`** (dumped from the
   Keychain). With refresh-token rotation (Keychain vs file vs per-container
   copies), who refreshes, and can a container log the host out? Is
   `claude setup-token` / `CLAUDE_CODE_OAUTH_TOKEN` a supported alternative?
   *Seen here: the seeded copy died within hours, once the Mac rotated the
   refresh token. Now a setup-token is injected via `env_commands`.*
3. **The agent can read the token.** `/home/code/.claude/.credentials.json` is
   owned by `code`, the user Claude runs as. The FAQ says it is "not
   available to arbitrary commands". Contradiction? *With
   `CLAUDE_CODE_OAUTH_TOKEN` the token is in the process environment of
   `code`, so it's still readable from `/proc`.*
4. **`~/.claude.json` is copied 1:1** (`internal/session/setup_config.go`):
   project history, `oauthAccount`, per-project `mcpServers` with keys. Is a
   filter planned? *Here: a minimal `home/.claude.json`.*
5. **`restricted` means full internet access.** Exfiltration of the
   workspace or token is possible; monitoring catches patterns.
6. **Installer**: `curl | bash` without checking `checksums.txt`. On a fresh
   Lima VM, Incus init failed (`Failed to automatically find an unused IPv4
   subnet`, then `Device doesn't exist`).
7. **Docker-in-container on by default** (nesting). Should
   `reduce_kernel_surface = true` be the everyday setting?
8. **Protected paths on virtiofs**: does `host_immutable` (`chattr +i`) work
   on a Mac share?
9. **Mounts other than home**: the code supports any mount under `/Users` as
   a Mac-home candidate, but the wiki only describes home. Is it a supported
   case? *Here: `configuration/home`.*
10. **`secret_paths` aren't recursive.** The `hardened` preset (`*.key`,
    `.env`) misses `config/master.key`, `config/credentials/*.key` and
    `.env.development`, but masks `database.yml` (breaks Rails). Is `**`
    planned?
11. **Protected-path placeholders are created in the host workspace** and
    stay as untracked files (`.claude/`, `.codex/`, `.husky/`, `.vscode/`).
12. **The VM gateway is fully open to containers.** The rule
    `ip daddr 10.166.11.1 accept` doesn't filter ports, and Lima's sshd
    listens on `0.0.0.0:22` in the VM. Restrict it to DNS (53)?
13. **The "Large workspace write" detector counts container-wide cgroup IO**
    (`internal/monitor/filesystem.go`), not workspace IO, and reuses
    `file_read_threshold_mb`. The 50 MB default auto-pauses on every
    `mise install` / `bundle install`. *Here: raised to 1024 MB / 512 MB/s.* A
    separate write threshold?
14. **mise in the agent's shell**: the image activates mise in
    `.bashrc`/`.profile`/`/etc/profile.d`, but Claude's Bash tool uses a
    non-login shell, so mise tools aren't on PATH. Put the shims on PATH in
    the image? *Here: `PATH` in `base` `[environment]`.*
15. **Masked files show as ` M` in git** (empty in the container, real on the
    host). An agent running `git add -A` commits an empty `.kamal/secrets`,
    which breaks the next deploy. Should coi set `skip-worktree` or warn?
16. **SANDBOX_CONTEXT says mise works "in interactive, login, and
    non-interactive shells"**, but Claude's Bash tool didn't see `ruby` (see
    14). The context also says "Never ask for confirmation… be bold". Can
    that be toned down per profile?
17. **pnpm in `coi-default` is broken.** `mise use --global npm:pnpm@latest`
    installs pnpm 12, whose npm package is a stub that its postinstall
    replaces with a native binary. Under mise that doesn't happen, so
    `pnpm -v` fails with `SyntaxError: Invalid or unexpected token`.
    `mise use --global pnpm@latest` (standalone) works. *Here: the `coi-node`
    image.*
