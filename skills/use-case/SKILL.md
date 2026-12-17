---
name: use-case
description: Work out whether Spice.ai can solve a problem the user describes, and say so plainly — strong fit, partial fit, or not a fit — with the architecture, the gaps, the edition needed, and links to the docs, recipe, and guides for their version. Use this skill whenever someone describes a data, search, or AI-agent problem and wants to know if Spice helps ("can Spice do this?", "is Spice right for us?", "our agents hammer production Postgres, would this fix it?", "we join Snowflake and Postgres with nightly ETL"), asks what Spice is for or when not to use it, compares it with Trino, ClickHouse, DuckDB, Snowflake, Databricks, Elasticsearch, a vector database, Redis, or LangChain, asks whether a source or feature is supported or needs Enterprise, or wants Spice docs, recipes, or guides for a scenario. Use it before setup or launch when the fit is still an open question; once the user has decided, use setup for a first run, launch for Cloud, or cookbook for a recipe.
---

# Can Spice Solve This?

Turn a description of a problem into a verdict the user can act on: does Spice fit, what would it look
like, what would it not do, and what is the quickest way to prove it. People make architecture
decisions on this answer, so a "no" or "only part of it" that saves a wasted month is as useful as a
"yes". Claim only what the docs for their version support.

Spice is an open-source (Apache 2.0) SQL query, search, and LLM-inference runtime that sits between
applications or agents and the data they read. It queries 40+ sources in place, keeps local copies of
hot datasets current, and serves them over SQL, search, MCP, and OpenAI-compatible APIs. It isn't the
system of record, a warehouse, or a transformation pipeline.

A helper, `scripts/spice-docs.sh` in this skill's directory, looks up current facts and checks links.
Call it by its full path. Results go to stdout as JSON and status to stderr. It only reads public pages.

| Command | What it does |
| --- | --- |
| `spice-docs.sh components KIND [TERM...] [--version X.Y]` | Status (Stable, Beta, Alpha, ...) and Enterprise-only flag for `data-connectors`, `catalogs`, `models`, `embeddings`, `data-accelerators`, or `vectors`. Lists terms with no match |
| `spice-docs.sh search TERM... [--version X.Y] [--source S]` | Matching docs, recipes, use-case pages, and guides. `--source` takes `docs`, `cookbook`, `use-case`, `learn`, `cloud` |
| `spice-docs.sh read PAGE [TERM...] [--version X.Y]` | One part of a docs page, `cookbook/<recipe>`, or `releases/vX.Y.Z`: the headings without TERMs, else the sections whose heading has every TERM, or the lines that do. Some pages pass 140 KB, so use this rather than loading them whole. It doesn't read Cloud and Enterprise pages at spice.ai/docs |
| `spice-docs.sh resolve PATH_OR_URL... [--version X.Y]` | The URL for that release line. Exits 1 if a link is missing (`broken`); lists links a site refused to serve under `unchecked` |
| `spice-docs.sh versions` | Documented release lines and where each is served |

## Version Compatibility

Written for **Spice v2.4.x** (checked against v2.4.4). A fit depends on the version the user will run:

- **Find it**: if Spice is installed, `spice version` (CLI and runtime), `spiced --version`, or the image tag. Not the runtime version: `version: v2` in `spicepod.yaml` or SQL `version()`. With nothing installed, assess the newest release and say which one.
- **Older runtime**: pass `--version` to the helper. If only a newer release solves the problem, say which release adds it; that is an upgrade decision, not a fit today.
- **Newer runtime**: check the [release notes](https://spiceai.org/releases) for changes after v2.4.4.

Changes that alter a verdict:

| Old | Change | Use instead |
| --- | --- | --- |
| Acceleration on `arrow`, `duckdb`, `sqlite`, `turso`, or `postgres` (still shown on some docs and use-case pages) | Deprecated in v2.4.0 (removal planned for v2.5) | `engine: cayenne`, the default except on native Windows |
| MySQL CDC through Debezium and Kafka | Native binlog replication added in v2.2.0 | `refresh_mode: changes` on the MySQL dataset |
| ScyllaDB in the default build | Breaking in v2.3.0 | Spice.ai Enterprise, or a custom build |
| Debezium decimals before v2.3.0, and batches before v2.4.4 | Fixed (a conversion could store a wrong number; one bad event dropped the rest of its batch) | v2.4.4 or later for CDC through Debezium |
| `spice eval` and the `evals:` section for judging models | Removed in v2.0.0 | An external evaluation tool |

## Workflow

### 1. Understand the problem

Pull these from what the user already said. Each one can change the verdict:

| Ask about | Because |
| --- | --- |
| Sources, and which is the system of record | A missing or Alpha connector is the most common blocker |
| Who reads: app, dashboard, agent, analyst | Decides the interface (SQL, MCP, search, OpenAI API) and the concurrency |
| Query shape and data size | Point lookups and aggregates over a working set fit; repeated full scans of petabytes mostly don't |
| Freshness and latency targets | Decides federation, scheduled refresh, or CDC, and whether one is possible for that source |
| Writes | Spice mainly serves reads; write support varies by connector |
| Isolation, governance, and where it must run | Decides the topology, and whether Enterprise is needed |

If a missing answer would flip the verdict, ask for it: at most two or three questions, in one message.
Otherwise state the assumption in the verdict and continue. Someone exploring wants an answer, not a form.

### 2. Match it to a pattern

Read [references/patterns.md](references/patterns.md) for the matching rows: how Spice addresses each,
with the docs, recipe, use-case page, and guides. Many real problems combine two, such as an analytics
replica that agents query over MCP.

| The user says | Pattern |
| --- | --- |
| "Agents need our data", "connect Claude to our databases" | Agent data serving |
| "Analytics queries slow down production", "the dashboard is a day behind" | Analytics on operational data |
| "The data is in five systems", "every feature needs another pipeline" | Query across sources |
| "Each customer's agent must only see their data" | Isolated multi-tenant stacks |
| "The warehouse is too slow or expensive behind our app" | Accelerated serving layer |
| "RAG over our docs and tables", "keyword search misses things" | Search and RAG |
| "One API for all our models", "classify rows with an LLM in SQL" | AI gateway and AI in SQL |
| "Let people ask questions in English" | Text-to-SQL |
| "Keep working when the source is down", "our cache is always stale" | Resilience and caching |
| "Run it at the edge, on-prem, or next to the service" | Sidecar and edge |
| "Scan terabytes of Parquet or Iceberg" | Data lake query |

### 3. Look for what breaks it

Do this before writing anything positive. Read [references/limits.md](references/limits.md) and test the
scenario against it. The common ones:

- **Not Spice's job**: the primary transactional database, years of history for BI, heavy multi-step
  transformation, stream processing with windows and joins over event time, or training models.
- **Source gap**: no connector, an Alpha or Beta connector on a critical path, or CDC wanted from a source
  without it. Run `components data-connectors <each source>`; don't rely on memory, because statuses
  change between releases.
- **Edition gap**: row- and column-level policy, OIDC sign-in, distributed acceleration, and some
  connectors need Spice.ai Enterprise.
- **Already solved**: one fast Postgres with a few read replicas rarely needs another runtime. Say so.

### 4. Check the facts you will state

- Run `components` for every source and model provider the verdict depends on.
- Read the docs behind each claim that decides the verdict, with `read <page>` and then
  `read <page> limitations` or another heading. Docs examples can still show a deprecated `engine`: the
  table above wins.
- For an older runtime, look for later fixes to the parts you recommend, with
  `read releases/vX.Y.Z <connector>` on the releases after theirs.
- When pages disagree, trust the feature or component page for that version over the FAQ, the comparison
  table, and use-case pages, which can lag behind a release.
- Quote performance numbers only from a published page, with the benchmark and scale it names. Never
  predict the user's latency or savings; offer a test that would measure it.
- Run `resolve` on every link you plan to include, and drop or replace the `broken` ones. `unchecked` means
  the site refused the helper, not that the page is gone: keep those links if they come from this skill,
  whose links are checked before each release, and leave out any others.

Without network access, use the references here, say the statuses were not checked live, and link the
[connector list](https://spiceai.org/docs/components/data-connectors).

### 5. Give the verdict

Lead with the answer. Aim for 400 words or fewer besides the table: the reader is deciding, not
implementing yet. Keep the gaps that could change the decision or spoil the trial, and offer the rest.
Drop any section that has nothing to say.

```markdown
**Strong fit | Partial fit | Not a fit**: one sentence saying why, in the user's terms.

**How it would work**: two to four sentences, or a small diagram, then one row per source:

| Source | Connector (status) | Approach | Freshness |
| --- | --- | --- | --- |

**What Spice won't do here**: the parts that stay in another system, and any gap or risk.

**Edition**: Open source, Cloud, or Enterprise, and the one requirement that decides it.

**Prove it**: the smallest test that could fail, with the recipe or command, and what result counts as success.

**Read more**: two to four links: the pattern's spice.ai use-case page, the docs for their version, one guide.

**Assumptions**: what you assumed, and what would change the verdict.
```

- **Strong fit**: Spice covers the core problem with generally usable parts (Stable or Release Candidate).
- **Partial fit**: it covers part of the problem, or the plan depends on an Alpha or Beta component, a
  preview feature, or a workaround. Name which part. If the problem is solved and only a secondary target is
  missed, such as freshness for one source, call it a strong fit and state the miss in the same sentence.
- **Not a fit**: the core need is outside what Spice does. Say why, what to use or keep instead, and the
  links that support it. Add "How it would work" and "Prove it" only if Spice would still help next to it.

For a comparison ("Spice or ClickHouse?"), open with the pick for their workload, then one row for each
requirement that decides it, with a column for each tool, and what would change the answer. Don't recite
features. Many are used together: Spice reads from Snowflake, Databricks, and ClickHouse.

### 6. Hand off

Offer the next step; don't start it until the user agrees.

| Next step | Skill |
| --- | --- |
| Run the recipe that proves the pattern | cookbook |
| Try it on their own data, locally | setup, then connectors and acceleration |
| A deployed proof of concept on Spice.ai Cloud | launch |
| Configure one part | datasets, search, models, chat, cache, secrets, sql, sdk |

Carry the verdict forward: the sources, refresh modes, version, and success test are the brief for the
next skill.

## Documentation

These `/docs/...` links open the newest release. For the user's line, use `https://spiceai.org/docs/v2.3/<path>`;
if that line is a 404 (v2.4 today), it is the newest, so drop the version. The [Markdown for v2.4](https://github.com/spiceai/docs/tree/trunk/website/versioned_docs/version-2.4.x)
and every other line stays at a fixed path. Don't cite `/docs/next/`: it is unreleased.

- **Runtime docs**: [Use cases](https://spiceai.org/docs/use-cases), [Comparison](https://spiceai.org/docs/comparison), [FAQ](https://spiceai.org/docs/faq), [Features](https://spiceai.org/docs/features), [Components](https://spiceai.org/docs/components).
- **Recipes**: [spiceai/cookbook](https://github.com/spiceai/cookbook). Each README states its minimum version
- **Cloud and Enterprise docs**: [spice.ai/docs](https://spice.ai/docs) (`docs.spice.ai` redirects there), [Enterprise](https://spice.ai/docs/enterprise)
- **Use cases**: [Agent data serving](https://spice.ai/use-case/agent-data-serving), [Analytics on operational data](https://spice.ai/use-case/analytics), [Query across sources](https://spice.ai/use-case/query-across-sources), [Isolated agent stacks](https://spice.ai/use-case/isolated-agent-data-stacks)
- **Guides**: [spice.ai/learn](https://spice.ai/learn). **Pricing**: [spice.ai/pricing](https://spice.ai/pricing)
