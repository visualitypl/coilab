## Sandbox workflow

- GitHub is an exception to "Never ask for confirmation" in Autonomous Operation above; these rules win. It works over SSH only if `ssh-add -l` lists a key. Each fetch, pull or push then waits until the developer approves it in 1Password, which doesn't show them what it does. So right before each one, say in one line what it will do (e.g. "push branch fix-login to origin"); batch them and never retry in a loop. Push only feature branches, with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). coi's hooks enforce the Protected Branches above; treat the repository's default branch the same way, whatever its name. Never force-push and never delete a remote branch: GitHub would not stop it, so ask the developer first and wait for their answer. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (credentials keys, `.env*`, `.kamal/secrets*`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Rails (profile `rails`)

- Ruby comes from mise and follows `.ruby-version`. If the version is missing: `mise install`, then `bundle install`.
- Local services: PostgreSQL (unix socket, role `code` is superuser, no password) and Redis on localhost:6379. Start them with `sudo systemctl start postgresql redis-server` if needed.
- Web server: use container port 3000 (published as `$COI_PORT_WEB`), not the pool ports. Start it in its own tmux window so it has a TTY and keeps running after your command returns:
  `tmux new-window -d -n server -c /workspace 'bin/dev; exec bash'`
  Never `nohup bin/dev &`: without a TTY `tailwindcss:watch` exits and foreman then stops the web process too. Then print `http://localhost:$COI_PORT_WEB/...` for the developer.
