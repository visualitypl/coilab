## Sandbox workflow

- GitHub is an exception to "Never ask for confirmation" in Autonomous Operation above; these rules win. It works over SSH only if `ssh-add -l` lists a key. Each fetch, pull or push then waits until the developer approves it in 1Password, which doesn't show them what it does. So right before each one, say in one line what it will do (e.g. "push branch fix-login to origin"); batch them and never retry in a loop. Push only feature branches, with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). coi's hooks enforce the Protected Branches above; treat the repository's default branch the same way, whatever its name. Never force-push and never delete a remote branch: GitHub would not stop it, so ask the developer first and wait for their answer. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (`.env*`, `*.key`, `*.pem`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.
- Screenshots: `coi-screenshot <url or /path> [<file.png>]` saves a full-page PNG of a running page (default folder `/tmp/coi-shots/`, a `/path` is taken on `http://localhost:${PORT:-3000}`; `--help` lists the options) and prints its path. Look at the PNG yourself (Read) to check UI work, and give the developer its path in the container: they see it on the Mac from there. For pages behind a sign-in or a flow of clicks, write a throwaway Playwright script outside the repository: the `playwright` package is installed globally (`NODE_PATH=$(npm root -g)`), its Chromium is in `PLAYWRIGHT_BROWSERS_PATH=/opt/coi-browsers`. Keep screenshots out of the repository unless asked.
- Selenium (Capybara, Rails system tests) works as it is: the image has `chromedriver` and `google-chrome` (the same Chromium, headless, arm64), and `SE_MANAGER_PATH` makes Selenium use them instead of downloading. Only Chrome is installed. If every test errors in Capybara's cleanup with `* is not a valid URL`, the project's Capybara is too old for this Chrome: say so, the fix is a Capybara update in the project.

## Rust (profile `rust`)

- Stable toolchain from rustup (via mise) with cargo, clippy and rustfmt. A `rust-toolchain.toml` in the project is honored; rustup downloads that toolchain on first use.
- The container is persistent, so `target/` and the cargo registry cache survive between sessions.
- Servers: pick a port from `$COI_PORTS` (identity-mapped to the host), bind to `0.0.0.0`, and start it in its own tmux window so it survives after your command returns:
  `tmux new-window -d -n server -c /workspace 'cargo run; exec bash'`
  Then print `http://localhost:<port>/` for the developer.
