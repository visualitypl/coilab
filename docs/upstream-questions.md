# Open questions for coi upstream

Gaps found while setting this up on coi v0.13.0, rechecked against v0.16.0
(github.com/coipond/coi) on 2026-11-09: all are still open unless an item
says otherwise. Workarounds in this repo are noted; the canonical answer
belongs to the coi author.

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
   refresh token. Now a setup-token is injected via `env_commands`.* v0.14
   recognizes `CLAUDE_CODE_OAUTH_TOKEN` (no Keychain hint when it's set), so
   the setup-token route looks supported; the copied-file case remains.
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
6. **Installer**: `curl | bash` without checking `checksums.txt` (*fixed
   in v0.19: it verifies the binary*). On a fresh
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
    `.env.development`, but masks `database.yml` (breaks Rails). A trailing
    `/**` masks a whole directory, but `**/.env` (any depth, e.g. monorepos)
    isn't supported. Is it planned?
11. **Protected-path placeholders are created in the host workspace** and
    stay as untracked files (`.claude/`, `.codex/`, `.husky/`, `.vscode/`).
12. *Fixed in v0.17 (#981): the host accepts only DHCP, DNS and a
    rate-limited ping from a container; seen on v0.20.0 in the `input` chain
    of `nft list table ip coi`.* **The VM gateway is fully open to containers.** The rule
    `ip daddr 10.166.11.1 accept` doesn't filter ports, and Lima's sshd
    listens on `0.0.0.0:22` in the VM. Traffic to the VM itself takes its
    INPUT chain, which coi's FORWARD rules don't cover. Could coi manage an
    INPUT policy for containers that allows DNS/DHCP only?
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
    image.* Unchanged in v0.16.0: the image still installs `npm:pnpm` and its
    check only looks for the executable.
18. **No per-profile Claude settings.** `[tool.claude]` covers model and
    effort, but not plugins or other `settings.json` keys. A profile's
    `[[credentials]]` copy of `settings.json` runs after coi merges its
    sandbox keys, so it drops bypass mode. Could a profile add a JSON overlay
    that coi merges like its own keys? *Here: the Ruby plugins are in the
    shared `home/.claude/settings.json`, so every stack loads them.*
19. **`[tool.claude] effort_level` locks the effort**
    (`CLAUDE_CODE_EFFORT_LEVEL`), so `/effort` can't change it during a
    session. Could it set only the starting level (`effortLevel`)?
20. **`[git] protected_branches` takes exact names only.** Could it accept
    patterns, or a token for the repository's default branch, so a project
    whose default isn't `main`/`master` is covered too?
21. **The installer can't upgrade while coi runs, and re-does storage.**
    It copies over `/usr/local/bin/coi` (fails with "Text file busy" during
    a session; `install` or a rename would work). On an existing host it
    still installs ZFS and creates `zfs-pool` when the containers already
    use `btrfs-pool`. Could it skip storage setup when the default profile
    has a root disk? *v0.20 in a Lima VM goes the other way: it creates
    `btrfs-pool` and tries to make it the default when the containers are
    on `zfs-pool`.*
22. **`coi build` keeps every image version** until `coi image cleanup`.
    Could builds prune old versions themselves (e.g. a `keep` setting)? *Here:
    `setup.sh` cleans up after building.*
23. **`coi update patterns` fails for good once `~/.coi/sigma` diverges**
    from upstream ("Not possible to fast-forward"). Could it reset the cache
    instead?
24. **`coi tmux send` passes the text through a shell** (v0.18.0,
    `internal/cli/tmux.go`, `tmuxSendKeysCmd`): it formats the command with
    Go's `%q` into a `bash -c` string (`ExecCommand`), so `$VAR`, `$(...)` and backticks in the
    message are expanded in the container before tmux types it, and a
    newline arrives as a literal `\n`. Could it pass `send-keys -l` its
    arguments directly (or use `set-buffer` + `paste-buffer -p`, which also
    keeps a multi-line message in one input)? *Here: `coilab send` does the
    latter through `coi container exec --capture --format raw`, which passes
    arguments without a shell.*
25. **The profile's `PATH` doesn't reach the agent in tmux.** coi passes
    `[environment]` to `tmux new-session -e` (seen on v0.18.0: the session
    environment has the configured `PATH`), but tmux starts a window with
    the `PATH` of the client that asked for it, here coi's own `tmux
    new-session` call, so the agent and all its commands run with the
    default `PATH`. Could coi run `tmux new-session` with that `PATH` in its
    own environment (or wrap the command in `env PATH=...`)? *Here:
    `[environment] BASH_ENV` points at a file from
    `coi/profiles/base/build.sh` that puts the mise shims back.*
26. *Fixed in v0.19 (#1222): a persistent container is paused instead,
    and reverse-shell text in other programs' arguments no longer matches
    (#1231).* **A critical monitor match deletes a persistent container.** With
    `auto_kill_on_critical`, a "Reverse shell detected" match (here: a
    diagnostic `bash -ic 'echo $PATH'` run from the host with `incus exec`)
    killed and removed the project's persistent container with everything
    installed in it. Could a kill stop or freeze a persistent container
    instead of deleting it, and could processes started from the host be
    told apart from the agent's?
27. **Model and effort changes don't reach a reused persistent container.**
    `[tool.claude] model`/`effort_level` land in `settings.json` only when
    coi seeds a container; on reuse it updates the container's environment,
    which the `env` block in the old `settings.json` overrides, so a
    session keeps the model and effort of the container's first run.
    Could coi refresh these keys in `settings.json` on reuse (or drop them
    there and rely on the container environment), and could `coi shell`/
    `coi run` take `--model`/`--effort`? *Here: `coilab` writes an
    inheriting profile per model/effort and strips the keys from the
    stopped container's files before reuse.*
28. **Read-only host tool configs break `git checkout`** (v0.20.0, #1200).
    When a protected file such as `.tool-versions` or `lefthook.yml`
    differs between branches, `git checkout` in the container switches the
    branch but can't replace the file; it keeps the old content, shows it
    as modified, and a `git commit -a` then reverts it on the new branch.
    Could coi warn when the agent's checkout hits a protected path, or
    protect these files at the host (e.g. refuse a hook change at commit)
    rather than in the working tree? *Here: the protection stays; the
    profiles' `CONTEXT.md` tells Claude not to commit such a file and to
    ask the developer.*
29. **The monitor pauses a container for using a host port the firewall
    opened for it** (v0.20.0). In allowlist mode an `allowed_domains` entry
    that names an address of the host (`"<bridge gateway>:8377"`) gets an
    accept rule in the `input` chain, as documented. The monitor's check
    for it (`internal/network/egress_permits.go`, `EgressPermits`) reads
    only the container's rules in the `forward` chain, where `10.0.0.0/8`
    is rejected, so an established connection to that port is reported as
    "Private address (should be blocked by firewall)", level high, and the
    container is paused. A short `coi run` ends before the monitor sees it;
    a session doesn't. Could the check read the `input` chain too? A
    `[[network.hosts]]` entry wasn't tried. *Here: the gateway prototype
    uses a forwarded Unix socket (`[[sockets]]`) instead.*
30. **Allowlist mode refuses an empty list** ("allowlist mode requires at
    least one allowed domain", `internal/network/manager.go`), so there is
    no mode for a container with no network at all. *Here: one entry with
    a documentation address that routes nowhere, `192.0.2.1:9`.*
31. **A `sudo` command that mentions `sudoers` is taken for a refused sudo
    attempt** (v0.20.0). The `sudo_not_in_sudoers` pattern matched the
    `auth.log` line of a successful `sudo rm -f ... /etc/sudoers.d/<file>`
    (the word is in `COMMAND=`), level high, and paused the container. The
    line stays in `auth.log`, so every later session of that container is
    paused within seconds too. Could the pattern match sudo's own "NOT in
    sudoers" message only, and could the watcher skip lines older than the
    session?
32. **No way to tell projects apart on one gateway but a socket per
    project.** `[[sockets]]` entries from a profile are appended to the
    config's, and their host path is static, so a per-project socket means
    a generated profile per project. Could a socket's host path take the
    workspace's name (as `env_commands` can, through `pwd`)? *Here: `coilab`
    writes `~/.coi/profiles/<project>--...` on each start.*
