## Sandbox workflow

- GitHub works over SSH through the developer's 1Password: each fetch, pull or push waits until they approve it, so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it.
- Secret files (`.env*`, `*.key`, `*.pem`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Rust (profile `rust`)

- Stable toolchain from rustup (via mise) with cargo, clippy and rustfmt. A `rust-toolchain.toml` in the project is honored; rustup downloads that toolchain on first use.
- The container is persistent, so `target/` and the cargo registry cache survive between sessions.
- Servers: pick a port from `$COI_PORTS` (identity-mapped to the host), bind to `0.0.0.0`, and start it in its own tmux window so it survives after your command returns:
  `tmux new-window -d -n server -c /workspace 'cargo run; exec bash'`
  Then print `http://localhost:<port>/` for the developer.
