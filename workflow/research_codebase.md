/rpi-v2:research_codebase {TOPIC}

Research only: no code changes, no commits. Write the research document as the skill does (thoughts/ is local only and git-ignored: never commit it). No fetch, pull or push.

At the end report: the document's path, a summary of the findings, the options with their trade-offs and your recommendation, and open questions for the developer, asked so a non-programmer could answer them.

Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).
