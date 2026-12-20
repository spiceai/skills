# AGENTS.md

This repo is the **Spice.ai Marketplace** — Agent Skills / plugins for AI coding agents working with the [Spice.ai OSS](https://spiceai.org) runtime. Compatible harnesses include Claude Code, Cursor, Codex, Grok, OpenCode, Pi, and others that support the open skills/plugin format.

## Repository Structure

```
.claude-plugin/
  plugin.json           # Plugin metadata (required)
.mcp.json, mcp.json     # spice-cloud MCP server (Claude Code; Agent Plugins clients)
skills/
  {skill-name}/         # kebab-case directory name
    SKILL.md            # Skill definition (required)
    scripts/            # Executable scripts (optional)
    examples/           # Example files (optional)
README.md
```

## Creating a New Skill

- Directory name: `kebab-case` (e.g., `spice-query`)
- Place in `skills/` directory
- Must include `SKILL.md` with frontmatter (`name`, `description`) and usage docs
- Keep `SKILL.md` under 500 lines — put detailed reference material in separate files
- Scripts use `#!/bin/bash`, `set -e`, stderr for status, stdout for JSON output
- Scripts never read a credential from the user's machine (environment, `.env` files, keychain) to
  send it: they reach Spice Cloud through `spice cloud api`, which signs with the CLI's sign-in, and
  leave secret values to the user (`spice cloud secrets set NAME` prompts). Examples use placeholders
  such as `YOUR_SPICE_API_TOKEN`. `make check` enforces it
- Scripts that make HTTP requests send the User-Agent `spice-skills/<plugin version> (<skill>; +https://github.com/spiceai/skills)`,
  never a library default or a browser's. `make check-versions` enforces it, so bump it with the version
- Only public runtime skills belong in `skills/`, which plugin loaders discover
  automatically. Keep private maintainer skills in the gitignored `.private/skills/`
  directory; never commit or package them.
- Distribution changes must pass `make check test-distribution test-scripts release-preview`.
  See `docs/publishing.md`: GitHub release automation prepares Claude, OpenAI,
  Copilot, and Grok submissions; it does not imply external marketplace approval.

## Skill Graph

`setup` is the single entry point for "get Spice working". It owns the closed loop — existing
installation → spicepod → seeded local dataset → `spice run` → `/v1/ready` → rows from `/v1/sql` —
with `skills/setup/scripts/spice-local.sh`, then hands off:

```text
setup → spicepod, secrets → connectors + datasets → acceleration, accelerators, cache, search, models, chat, sql, sdk
```

`use-case` comes before all of them when the question is still "can Spice solve this?". It matches the
problem to a pattern, tests it against known limits, and checks connector statuses and links for the
user's version with `skills/use-case/scripts/spice-docs.sh`. It ends in a verdict (strong, partial, or not
a fit), the smallest test that would prove it, and a hand-off to `cookbook`, `setup`, or `launch`. A "no"
is a valid result: don't soften `references/limits.md` into marketing copy.

`launch` is the Spice.ai Cloud counterpart: it takes a scenario to a deployed, verified, monitored
project with `skills/launch/scripts/spice-launch.sh` — login (a device code; sign-up included) →
create or fork → secrets (linking org secrets) → deploy (confirming the endpoint serves the new
spicepod) → verify (rows, model answers, MCP) → monitors → fire drill → runbook. `cookbook` is the recipe track, not greenfield bootstrap. `cloud` and `terraform` cover
individual Spice.ai Cloud operations and infrastructure as code.
Keep each skill self-contained: skills can be installed one at a time, so a skill may mention another
skill's helper but must not depend on it.

## Workflow Skills

A skill that sets something up or runs something must end on a verified result, not on a command
that merely succeeded. Treat these as regressions when reviewing or auditing skills:

- A Quick Start that stops at `spice init`, `spice validate`, or a started process. `spice validate`
  passes with zero datasets and with missing data files; done means `/v1/ready` returns `ready`, each
  dataset reports `Ready` in `/v1/datasets?status=true`, and a query returns rows.
- A `/v1/sql` JSON body without `"parameters"` (runtimes before v2.4.4 return 400), or a JSON example without
  the note that the raw SQL body is the default.
- Stopping runtimes with `pkill spiced` instead of the PID that was started.
- Optional services such as `--metrics-endpoint` in a first-run command.
- Secret references other than `${ store:KEY }` (spaced) in new or edited examples.
- A new reference-only skill for a workflow: bundle a script with explicit exit checks instead.

Skills never install or upgrade Spice: they check `spice version`, and installation stays with the
user (`validate_plugin.py` rejects remote-installer patterns). Describe runtime bugs by symptom and
workaround; report root causes upstream rather than documenting them in skills.

## SKILL.md Format

```markdown
---
name: {skill-name}
description: {Concise description (may be multiple short sentences) of when to use this skill, with trigger phrases.}
---

# {Skill Title}

{Brief description}

## Version Compatibility

{Target release line, how to check the user's runtime version, removed/deprecated table — see below}

{Usage, examples, output format, troubleshooting}
```

## Version Awareness

Skills target the Spice runtime release line in `.claude-plugin/plugin.json` (plugin `2.3.2` → Spice
v2.3.x). Users run older and newer runtimes, so each Spice skill must let the agent match its advice to
the user's version:

- **`## Version Compatibility` section** after the intro: the target line (`Written for **Spice
  v2.3.x** (checked against v2.3.2)`), how to check the runtime version (`spice version`, `spiced --version`, image tag — not
  the Spicepod `version: v2` field or SQL `version()`), and an `Old | Change | Use instead` table of
  removed, renamed, or deprecated config users may still have.
- **Inline markers**: unmarked content applies to v2.0.0 and later. Mark later additions `(v2.2.0+)`
  and changes `**Removed in v2.0.0**`, `**Deprecated in v2.2.0**`, `**Breaking in v2.3.0**`, using the
  patch release where the change shipped.
- **`## Documentation` section** at the end: the versioned-docs rule, then runtime docs, cookbook recipes
  with their minimum version, spice.ai use cases and `spice.ai/learn` guides, and Cloud docs. Copy an
  existing one. The rule exists because the newest line is served at `/docs/...` and its `/docs/vX.Y/...`
  path is a 404 until the next minor ships; earlier lines are at `/docs/vX.Y/...`. Link Cloud and Enterprise
  docs at `https://spice.ai/docs/...`, where `docs.spice.ai` redirects. `make check-versions` enforces the
  section, and `make check-links` loads every link (it needs network access, so CI doesn't run it).
- **Sources**: date changes from release notes (`https://spiceai.org/releases/v2.3.1`; v2.0.0 is
  `/releases/v2.0-stable`) and versioned docs (`https://spiceai.org/docs/v2.2/...`). Never cite
  `/docs/next/` — it tracks trunk, not a release.
- **On a new Spice release**: bump every plugin manifest, update each skill's `checked against`
  release (and the target line when the minor changes), add markers for new features, and move newly
  removed or deprecated config into the table. Update the line and the example path in each
  `## Documentation` rule, refresh connector and model statuses, then run `make check-links`. Include `.github/plugin/marketplace.json` when
  updating catalogs. `make check-versions` verifies the manifests agree and
  each skill names the plugin's release line and exact version.
