# Security

coilab runs Claude Code with full autonomy inside a sandbox, so a way out of
that sandbox is a security problem, and we want to hear about it.

## Reporting a vulnerability

Report it privately through GitHub: on the repository's **Security** tab,
choose **Report a vulnerability**. Please don't open a public issue or pull
request for it.

Include what you can of:

- what an agent in a container (or a repository it works on) can do that it
  shouldn't,
- the steps to reproduce it, with the coi version (`coi version`) and the
  commit of this repository,
- whether it needs the default setup or a changed one.

We answer as soon as we can, fix it on `main`, and credit you in the commit
unless you'd rather not be named. Only `main` is supported; there are no
release branches.

## What counts

Anything that breaks what this setup promises (README, `docs/how-it-works.md`):

- a container reading or writing files on the Mac outside its own project
  folder,
- the Claude token reaching any container, or a per-project secret or a
  masked file reaching a container it isn't meant for,
- a container reaching a host that isn't on its project's list, another
  project's list, or an address that isn't public (the VM, the Mac, another
  container, the LAN) through the gateway or around it,
- a container using the GitHub key without the developer's approval, or
  reaching a repository the containers' account wasn't invited to,
- a container's request reaching a path of Anthropic's API that isn't in
  `coi/gateway/anthropic.paths`, or reaching Anthropic unlogged,
- `coilab push` sending a protected or default branch, forcing a push, or
  sending a change under `.github/` without `--ci`,
- `coilab status` / `coilab fetch` / `coilab push` running code from a
  project on the Mac (hooks, git config, submodules and other nested
  repositories),
- `setup.sh` installing something it didn't verify.

## What belongs elsewhere

- Container isolation, the network rules, the monitor and the secret masks
  are [coi](https://github.com/coipond/coi)'s. If the problem reproduces
  with coi alone, report it there; if you aren't sure, report it here and
  we'll pass it on.
- Claude Code itself: see its
  [security policy](https://github.com/anthropics/claude-code/security/policy).
- Uploads through a host that is on a project's list (GitHub, a package
  registry) with credentials the agent brought itself: the gateway doesn't
  look inside TLS (README, "Network").
- Known limits are listed in `docs/how-it-works.md` and
  `docs/upstream-questions.md`. A new way to use one of them is still worth
  a report.
