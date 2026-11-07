## Sandbox workflow

- GitHub over SSH works only if `ssh-add -l` lists a key. Then each fetch, pull or push waits until the developer approves it (1Password), so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (`.env*`, `.pypirc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Python (profile `python`)

- Python comes from mise and follows `.python-version`; if the version is missing, run `mise install`. uv is installed; prefer the project's tool as indicated by its lockfile (`uv.lock`, `poetry.lock`, `requirements*.txt`).
- Web server: container port 8000 (`$COI_PORT_WEB` on the host), bound to `0.0.0.0` (e.g. `manage.py runserver 0.0.0.0:8000`, `uvicorn app:app --host 0.0.0.0`).
- Start it in its own tmux window so it keeps a TTY and survives after your command returns:
  `tmux new-window -d -n server -c /workspace '<command>; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` for the developer.
