/rpi-v2:create_plan {RESEARCH_DOC}

Work back and forth with me to find the best implementation of the problem in the research above. Flow:
- When in doubt about the core domain's code, research it and find its real use cases.
- When you're not sure something would work, run a probe and research further. Probes are throwaway (never committed).
- When a decision isn't clear, ask me. One question at a time: background first, then the options we have, then your recommendation. Plain text, never the question UI.

Planning rules (where they differ from the skill, these win):
- Save the plan as thoughts/shared/plans/YYYY-MM-DD/<ticket>-<slug>.md. thoughts/ is local only and git-ignored: never commit it. Skip thoughts-sync if it isn't installed.
- Phasing and commit split are up to you. A commit is costly: make it a meaningful step, not every small change. A phase doesn't have to be a commit.
- Implementation always starts a new branch from {BASE_BRANCH}; name it in the plan. No fetch, pull or push: pushing comes after the review, when the developer asks.
- If the project has a CI-skip convention (e.g. ' [skip_ci]' at the end of every commit title except the milestone's last), the plan follows it.
- All CLI-level checks (specs, linters, migrations, runner scripts) are automatic and run by the implementer; give the exact commands per phase.
- No pause for manual verification between phases. After the whole milestone: start the app and review the feature in an automated browser (the headless Chromium / Playwright in this container, see "Screenshots" in your context; save screenshots in /tmp/coi-shots/), fix what it finds, then give me a simplified QA scenario for the milestone's main elements with URLs I can click on the Mac ({MAC_URL}, not the container's own port).
- The plan must be enough on its own: implementation runs in a fresh session that knows only the repository and this file. Put in it the branch and its base, how to start the app and sign in, the test commands, the decisions I made with their reasons, and what is out of scope.

You lead the way; let's work together on the best implementation plan.

Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).
