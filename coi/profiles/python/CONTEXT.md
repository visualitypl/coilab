## Sandbox workflow

- No SSH keys or push credentials here. Commit locally; the developer pushes from the host.
- Secret files (`.env*`, `.pypirc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Python (profile `python`)

- Python comes from mise and follows `.python-version`; if the version is missing, run `mise install`. uv is installed; prefer the project's tool as indicated by its lockfile (`uv.lock`, `poetry.lock`, `requirements*.txt`).
- Web server: container port 8000 (`$COI_PORT_WEB` on the host), bound to `0.0.0.0` (e.g. `manage.py runserver 0.0.0.0:8000`, `uvicorn app:app --host 0.0.0.0`).
- Start it in its own tmux window so it keeps a TTY and survives after your command returns:
  `tmux new-window -d -n server -c /workspace '<command>; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` for the developer.
