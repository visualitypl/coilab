## Sandbox workflow

- GitHub over SSH works only if `ssh-add -l` lists a key. Then each fetch, pull or push waits until the developer approves it (1Password), so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (`.env*`, `*.key`, credentials) are masked on purpose. If the app needs a credential in development, say so instead of working around it.
- Start long-running dev servers in their own tmux window so they keep a TTY and survive after your command returns: `tmux new-window -d -n server -c /workspace '<command>; exec bash'`. Then print the `http://localhost:<port>/` URL for the developer.
- Runtimes come from mise and follow the project's version files; if a version is missing, run `mise install`.
