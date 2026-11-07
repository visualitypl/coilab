## Sandbox workflow

- GitHub over SSH works only if `ssh-add -l` lists a key. Then each fetch, pull or push waits until the developer approves it (1Password), so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (credentials keys, `.env*`, `.kamal/secrets*`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Rails (profile `rails`)

- Ruby comes from mise and follows `.ruby-version`. If the version is missing: `mise install`, then `bundle install`.
- Local services: PostgreSQL (unix socket, role `code` is superuser, no password) and Redis on localhost:6379. Start them with `sudo systemctl start postgresql redis-server` if needed.
- Web server: use container port 3000 (published as `$COI_PORT_WEB`), not the pool ports. Start it in its own tmux window so it has a TTY and keeps running after your command returns:
  `tmux new-window -d -n server -c /workspace 'bin/dev; exec bash'`
  Never `nohup bin/dev &`: without a TTY `tailwindcss:watch` exits and foreman then stops the web process too. Then print `http://localhost:$COI_PORT_WEB/...` for the developer.
