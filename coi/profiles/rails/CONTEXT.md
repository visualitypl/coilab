## Sandbox workflow

- GitHub is an exception to "Never ask for confirmation" in Autonomous Operation above; these rules win. It works over SSH only if `ssh-add -l` lists a key. Each fetch, pull or push then waits until the developer approves it in 1Password, which doesn't show them what it does. So right before each one, say in one line what it will do (e.g. "push branch fix-login to origin"); batch them and never retry in a loop. Push only feature branches, with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). coi's hooks enforce the Protected Branches above; treat the repository's default branch the same way, whatever its name. Never force-push and never delete a remote branch: GitHub would not stop it, so ask the developer first and wait for their answer. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (credentials keys, `.env*`, `.kamal/secrets*`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Rails (profile `rails`)

- Ruby comes from mise and follows `.ruby-version`. If the version is missing: `mise install`, then `bundle install`.
- Node follows `.node-version` / `.nvmrc` the same way (`mise install`). pnpm is installed; use the package manager the lockfile indicates.
- Local services: PostgreSQL (unix socket, role `code` is superuser, no password), MongoDB on localhost:27017 (no auth), Redis on localhost:6379, memcached on localhost:11211. Start them with `sudo systemctl start postgresql mongod redis-server memcached` if needed. If the project's dev scripts start one of these themselves (or in Docker), stop the system one first so the port is free. overmind and foreman are installed.
- Web server: use container port 3000 (published as `$COI_PORT_WEB`), not the pool ports. Start it in its own tmux window so it has a TTY and keeps running after your command returns:
  `tmux new-window -d -n server -c /workspace 'bin/dev; exec bash'`
  Never `nohup bin/dev &`: without a TTY `tailwindcss:watch` exits and foreman then stops the web process too. Then print `http://localhost:$COI_PORT_WEB/...` for the developer.
- Servers the browser connects to directly (Vite with `skipProxy`, AnyCable, Storybook) go on ports from `$COI_PORTS`: the developer opens the same number on the Mac. For vite_rails set `VITE_RUBY_PORT` to one of them. Without `skipProxy`, Rails proxies Vite and no extra port is needed.
- Browser tests: Playwright's system libraries are installed; install the browser for the project's Playwright version with `pnpm exec playwright install chromium`.
