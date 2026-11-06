## Sandbox workflow

- GitHub works over SSH through the developer's 1Password: each fetch, pull or push waits until they approve it, so batch them and never retry in a loop. Push to a feature branch with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). Pushes to protected branches (main, master, staging, develop, uat, testing), force pushes and branch deletions are rejected by GitHub on purpose; report a rejection instead of working around it.
- Secret files (`.env*`, `.pypirc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Python (profile `python`)

- Python comes from mise and follows `.python-version`; if the version is missing, run `mise install`. uv is installed; prefer the project's tool as indicated by its lockfile (`uv.lock`, `poetry.lock`, `requirements*.txt`).
- Web server: container port 8000 (`$COI_PORT_WEB` on the host), bound to `0.0.0.0` (e.g. `manage.py runserver 0.0.0.0:8000`, `uvicorn app:app --host 0.0.0.0`).
- Start it in its own tmux window so it keeps a TTY and survives after your command returns:
  `tmux new-window -d -n server -c /workspace '<command>; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` for the developer.
