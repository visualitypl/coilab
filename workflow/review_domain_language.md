/rpi-v2:review_domain_language {MODE_AND_ARGS}

{MODE_AND_ARGS} is `plan {PLAN_PATH}` before code, `branch {BASE_BRANCH} {PLAN_PATH}` on a finished branch, or the path of a saved change plan to come back to it.

The developer talks with you in this window: write nothing until they say so. No code changes, no commits (thoughts/ is local only and git-ignored), no fetch, pull or push.

Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).
