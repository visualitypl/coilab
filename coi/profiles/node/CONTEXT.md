## Sandbox workflow

- GitHub is an exception to "Never ask for confirmation" in Autonomous Operation above; these rules win. It works over SSH only if `ssh-add -l` lists a key. Each fetch, pull or push then waits until the developer approves it in 1Password, which doesn't show them what it does. So right before each one, say in one line what it will do (e.g. "push branch fix-login to origin"); batch them and never retry in a loop. Push only feature branches, with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). coi's hooks enforce the Protected Branches above; treat the repository's default branch the same way, whatever its name. Never force-push and never delete a remote branch: GitHub would not stop it, so ask the developer first and wait for their answer. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (`.env*`, `.npmrc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Node / Next.js / React (profile `node`)

- Node comes from mise and follows `.node-version` / `.nvmrc`; if the version is missing, run `mise install`. pnpm is installed; use the package manager the lockfile indicates (`pnpm-lock.yaml`, `package-lock.json`, `yarn.lock`, `bun.lockb`).
- Dev servers: Next.js and other Node servers on container port 3000 (`$COI_PORT_WEB` on the host), Vite on 5173 (`$COI_PORT_VITE`). Bind to `0.0.0.0` (e.g. `next dev -H 0.0.0.0`, `vite --host 0.0.0.0`).
- Start them in their own tmux window so they keep a TTY and survive after your command returns:
  `tmux new-window -d -n server -c /workspace 'pnpm dev; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` (or `$COI_PORT_VITE`) for the developer.
- Browser tests: Playwright's system libraries are installed; install the browser for the project's Playwright version with `pnpm exec playwright install chromium`.
