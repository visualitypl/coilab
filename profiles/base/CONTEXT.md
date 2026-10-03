## Sandbox workflow

- No SSH keys or push credentials here. Commit locally; the developer pushes from the host.
- Secret files (`.env*`, `*.key`, credentials) are masked on purpose. If the app needs a credential in development, say so instead of working around it.
- Start long-running dev servers in their own tmux window so they keep a TTY and survive after your command returns: `tmux new-window -d -n server -c /workspace '<command>; exec bash'`. Then print the `http://localhost:<port>/` URL for the developer.
- Runtimes come from mise and follow the project's version files; if a version is missing, run `mise install`.
