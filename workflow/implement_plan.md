/rpi-v2:implement_plan {PLAN_PATH}

Follow the plan's rules. Run all phases one after another without pausing for manual verification; stop and ask me (one question, background, options, recommendation, plain text) only when the plan is wrong or a decision is missing. No fetch, pull or push.
At the end report: the branch and its commits, the results of every check, what the browser review found and fixed (with screenshot paths in /tmp/coi-shots/), the QA scenario with clickable Mac URLs, and anything left open.
The QA scenario is a numbered script to follow without thinking: setup first (the Mac URL, who signs in and how, which record to open); each step one action, with the exact visible label and where it is, exact text to type, ready to copy; after each step what to see and where; sections in the order a user meets the features; no implementation remarks. Walk it yourself in the headless browser before handing it over.

Never use git reset --hard or anything else that discards uncommitted work, and never socat or nc (the sandbox kills the container for them).
Only if your context passes about 400k tokens (the status line's ctx count): stop at a finished step, commit, write a "Progress" note at the top of the plan (where you stopped, what is uncommitted, what the next session must know) and reply "Ready to clear". Below that, keep going.
