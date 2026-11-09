## Sandbox workflow

- GitHub is an exception to "Never ask for confirmation" in Autonomous Operation above; these rules win. It works over SSH only if `ssh-add -l` lists a key. Each fetch, pull or push then waits until the developer approves it in 1Password, which doesn't show them what it does. So right before each one, say in one line what it will do (e.g. "push branch fix-login to origin"); batch them and never retry in a loop. Push only feature branches, with `git push origin HEAD` (`.git/config` is read-only, so no `-u`). coi's hooks enforce the Protected Branches above; treat the repository's default branch the same way, whatever its name. Never force-push and never delete a remote branch: GitHub would not stop it, so ask the developer first and wait for their answer. If no key is listed, commit locally; the developer pushes from the host.
- Secret files (`.env*`, `.pypirc`, `*.key`) are masked on purpose. If the app needs a credential in development, say so instead of working around it.

## Python (profile `python`)

- Python comes from mise and follows `.python-version`; if the version is missing, run `mise install`. uv is installed; prefer the project's tool as indicated by its lockfile (`uv.lock`, `poetry.lock`, `requirements*.txt`).
- Web server: container port 8000 (`$COI_PORT_WEB` on the host), bound to `0.0.0.0` (e.g. `manage.py runserver 0.0.0.0:8000`, `uvicorn app:app --host 0.0.0.0`).
- Start it in its own tmux window so it keeps a TTY and survives after your command returns:
  `tmux new-window -d -n server -c /workspace '<command>; exec bash'`
  Then print `http://localhost:$COI_PORT_WEB/` for the developer.
