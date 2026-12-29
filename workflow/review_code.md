/rpi-v2:review_code {BASE_BRANCH} {PR} {PLAN_PATH}

Review the branch {BRANCH} at {HEAD} against its base {BASE_BRANCH} (the merge-base with it). It may have no PR yet; that's fine, the review is local. Everything stays local: nothing goes to GitHub (no comments, no gh writes), no fetch, pull or push.

For every finding: fix it, or report it with a one-line reason why not. Ask the developer (one question: background, options, recommendation, plain text) only when a change touches a decision they made (the plan's decisions, wording they approved, tuning they chose) or you really can't judge it. Never reword or rewrite an existing commit; only new commits on top, following the project's CI-skip convention if it has one. Never commit thoughts/. Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).

Report at the end: every finding with what you did (fixed / reported and why), the commits, the check results, and anything left for the developer.
