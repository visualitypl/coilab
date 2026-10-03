## Sandbox workflow

- No SSH keys or push credentials here. Commit locally; the developer pushes from the host.
- Secret files (credentials keys, `.env*`, `.kamal/secrets*`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Rails (profile `rails`)

- Ruby comes from mise and follows `.ruby-version`. If the version is missing: `mise install`, then `bundle install`.
- Local services: PostgreSQL (unix socket, role `code` is superuser, no password) and Redis on localhost:6379. Start them with `sudo systemctl start postgresql redis-server` if needed.
- Web server: use container port 3000 (published as `$COI_PORT_WEB`), not the pool ports. Start it in its own tmux window so it has a TTY and keeps running after your command returns:
  `tmux new-window -d -n server -c /workspace 'bin/dev; exec bash'`
  Never `nohup bin/dev &`: without a TTY `tailwindcss:watch` exits and foreman then stops the web process too. Then print `http://localhost:$COI_PORT_WEB/...` for the developer.
