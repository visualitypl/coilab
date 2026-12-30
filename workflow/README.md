# The work flow

How the hub runs a piece of work in a project: five steps, each in a fresh
session (`coilab stop`, then `coilab start` with the step's model), each with
its brief from this folder. The skills come from the `rpi-v2` plugin
(`visualitypl/visuality-marketplace`), which `home/.claude/settings.json`
installs in every container, pinned to a commit (`ref`). `review_code` and
the skills without a pinned model need rpi-v2 1.1.0 or later,
`review_domain_language` 1.2.0, the naming rules in create_plan and iterate_plan 1.3.0 (current: 1.3.1).

| Step | Brief | Model / effort |
|---|---|---|
| 1. Research | `research_codebase.md` | `fable` / `medium` |
| 2. Plan | `create_plan.md` | `fable` / `medium` |
| 3. Iterate the plan (usually, not always) | `iterate_plan.md` | `fable` / `medium` |
| 4. Implement | `implement_plan.md` | `opus` / `medium` |
| 5. Review, local: no push, no PR needed | `review_code.md` | `fable` / `medium` |

Optional, at two points: the domain language review,
`/rpi-v2:review_domain_language`, a conversation with the developer about the
names one change introduces and how they fit the project's language (brief:
`review_domain_language.md`, `fable` / `high`). On the plan, between steps 2
and 3, it amends the plan. On the branch, after step 5, it writes a change
plan, which step 4's brief then runs in a fresh session (`opus` / `medium`).
It writes nothing until the developer says so, so run it in a session with
its window: the developer talks to it there.

The model and effort come from the session only: `coilab start <name>
--model <m> --effort <e>`. The skills don't pin a model (their research
subagents stay on Sonnet on purpose). The developer can name another model
or effort for any step; work outside this flow runs on coilab's default,
`opus` / `medium`.

Between steps everything the next session needs is in the project: the
research document and the plan under `thoughts/` (local, never committed),
and the developer's answers recorded in them. Before stopping a session
whose answers aren't written down yet, ask its worker to record them.

After the review, the hub pushes and opens the PR only when the developer
asks (CLAUDE.md, "GitHub").

## Placeholders

The hub fills them from the project itself (`coilab status`, or by asking
the worker), never from notes of its own:

- `{TOPIC}`: what to research, in the developer's words, translated to English.
- `{RESEARCH_DOC}`, `{PLAN_PATH}`: paths in the container (`/workspace/...`).
- `{BASE_BRANCH}`: the branch the work starts from, and how fresh it is
  (fetch from the Mac first with `coilab fetch`).
- `{MAC_URL}`: the app's address on the Mac, the host port coi maps to the
  container's (ask the worker).
- `{BRANCH}`, `{HEAD}`, `{PR}`: the branch under review, its head commit, its
  PR number if there is one (optional).

Add to any brief what the step must know and isn't in the project yet (the
developer's decisions from the hub, untracked files to leave alone).
