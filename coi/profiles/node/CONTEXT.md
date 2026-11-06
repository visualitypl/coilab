## Sandbox workflow

- GitHub works over SSH through the developer's 1Password: each fetch, pull or push waits until they approve it, so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it.
- Secret files (`.env*`, `.npmrc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Node / Next.js / React (profile `node`)

- Node comes from mise and follows `.node-version` / `.nvmrc`; if the version is missing, run `mise install`. pnpm is installed; use the package manager the lockfile indicates (`pnpm-lock.yaml`, `package-lock.json`, `yarn.lock`, `bun.lockb`).
- Dev servers: Next.js and other Node servers on container port 3000 (`$COI_PORT_WEB` on the host), Vite on 5173 (`$COI_PORT_VITE`). Bind to `0.0.0.0` (e.g. `next dev -H 0.0.0.0`, `vite --host 0.0.0.0`).
- Start them in their own tmux window so they keep a TTY and survive after your command returns:
  `tmux new-window -d -n server -c /workspace 'pnpm dev; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` (or `$COI_PORT_VITE`) for the developer.
