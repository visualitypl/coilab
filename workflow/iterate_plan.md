/rpi-v2:iterate_plan {PLAN_PATH}

Look for critical issues. There may be none, but maybe you find something.
Look for things to improve, but don't be a perfectionist.
Verify instead of assuming: research the codebase and run code probes when you're not certain (throwaway, never committed).
If you find issues you don't want to decide yourself, ask me. One question at a time: background first, then the options, then your recommendation. Plain text, never the question UI.
Keep the plan's own rules (branch and base, the CI-skip convention if any, browser review and QA scenario at the end, the plan being enough for a fresh session). Update the plan in place (thoughts/ is local only and git-ignored: don't commit it), and end with a short list of what changed.

Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).
