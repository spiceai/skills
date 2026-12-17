# Patterns Spice Fits

Match the user's problem to one or two patterns, then confirm the details for their version. Written
for Spice v2.4.x.

- **Docs** entries are paths. `spice-docs.sh resolve <path> --version X.Y` gives the URL for a release
  line. By hand: `https://spiceai.org/docs/<path>` for the newest line, `https://spiceai.org/docs/v2.3/<path>`
  for an earlier one.
- **Recipes** are directories under `https://github.com/spiceai/cookbook/tree/trunk/`, with the minimum
  version each README states. The cookbook skill runs them.
- **Pages** are on `https://spice.ai`.

Contents: [Agent data serving](#agent-data-serving) · [Analytics on operational data](#analytics-on-operational-data) ·
[Query across sources](#query-across-sources) · [Isolated multi-tenant stacks](#isolated-multi-tenant-stacks) ·
[Accelerated serving layer](#accelerated-serving-layer) · [Search and RAG](#search-and-rag) ·
[AI gateway and AI in SQL](#ai-gateway-and-ai-in-sql) · [Text-to-SQL](#text-to-sql) ·
[Resilience and caching](#resilience-and-caching) · [Sidecar and edge](#sidecar-and-edge) ·
[Data lake query](#data-lake-query)

## Agent data serving

**Signals**: agents need company data; credentials for production databases shouldn't be handed to an
agent; agents send bursts of unpredictable queries; nobody can say what an agent read.

**How Spice helps**: agents call one endpoint over MCP (`/v1/mcp`) or SQL with a Spice API key. They see
only the datasets the Spicepod declares, read-only by default. Accelerated datasets answer from a local
copy, so agent traffic stays off the source. `runtime.task_history` records each query and tool call.

**Check**: federated (unaccelerated) datasets still send queries to the source. Row- and column-level rules
per caller need Enterprise; otherwise give agents that need different data separate runtimes. If the agent
faces customers, also read [Isolated multi-tenant stacks](#isolated-multi-tenant-stacks): a prompt that tells
it to filter by tenant is not a boundary. `/v1/mcp` rejects requests until `runtime.auth` is configured.

- Docs: `features/large-language-models/mcp`, `components/tools/mcp`, `api/auth`, `reference/task_history`
- Recipes: `mcp-server` (v2.0+), `mcp` (v2.0+)
- Pages: `/use-case/agent-data-serving`, `/feature/mcp-server-gateway`, `/feature/secure-ai-sandboxing`
- Guides: `/learn/ai-agent-data-access`, `/learn/how-to-connect-ai-agents-to-multiple-databases`, `/learn/model-context-protocol`

## Analytics on operational data

**Signals**: reports or aggregates slow down production; dashboards run on last night's load; a read replica
doesn't help because the queries scan too much.

**How Spice helps**: change data capture streams inserts, updates, and deletes into a columnar replica
(Cayenne) that serves the analytical queries. Native for PostgreSQL, MySQL (v2.2.0+), MongoDB, and
DynamoDB, with no Kafka. Debezium covers SQL Server, Oracle, and Db2.

**Check**: the source must allow replication (`wal_level=logical`, row-format binlog, a MongoDB replica set,
DynamoDB Streams), and someone must be able to change that setting; on RDS PostgreSQL it takes a restart.
Tables need a primary key. A stalled replica makes PostgreSQL hold WAL, so it needs monitoring and
`max_slot_wal_keep_size`. Large `TEXT` or `JSONB` values can read as `NULL` after an update unless the table
uses `REPLICA IDENTITY FULL`. The Debezium and `cdc:` connectors are Alpha.

- Docs: `features/cdc`, `features/cdc/postgres-replication`, `features/cdc/mysql-replication`, `features/cdc/mongodb-streams`, `features/cdc/dynamodb-streams`, `components/data-accelerators/cayenne`
- Recipes: `postgres/cdc` (v2.4+), `mysql/cdc` (v2.2.0+), `mongodb/change-streams` (v2.4+), `dynamodb/streams` (v2.2.0+), `cdc-debezium` (v1.0+)
- Pages: `/use-case/analytics`, `/platform/analytics`, `/feature/real-time-change-data-capture`
- Guides: `/learn/analytics-replica-operational-data`, `/learn/change-data-capture`, `/learn/real-time-analytics-guide-for-ai-agents`

## Query across sources

**Signals**: an answer needs data from several systems; each new feature means another pipeline; a
migration needs old and new systems queried together.

**How Spice helps**: each table is a dataset in one SQL namespace. Spice pushes filters down to each source
and joins the results. Accelerate the datasets on the hot path and leave the rest federated.

**Check**: a federated join is as slow as its slowest source, and fails when a source is down. For joins
over many large tables, accelerate the inputs or materialize the join as an accelerated view.

- Docs: `features/query-federation`, `features/views`, `components/data-connectors`, `components/catalogs`, `use-cases/data/etl-free-workflows`, `use-cases/data/data-mesh`
- Recipes: `federation` (v1.0+), `views` (v1.4.0+)
- Pages: `/use-case/query-across-sources`, `/platform/sql-federation-acceleration`
- Guides: `/learn/sql-federation`, `/learn/sql-federation-vs-etl`, `/learn/zero-etl`, `/learn/data-virtualization-vs-replication`

## Isolated multi-tenant stacks

**Signals**: a SaaS product gives each customer an agent or analytics; tenant isolation depends on a filter
in every query; each customer brings different sources.

**How Spice helps**: deploy one Spicepod template as a separate runtime for each tenant, with its own
sources, secrets, and keys. On Cloud, the Management API creates and deploys each project.

**Check**: a runtime per tenant multiplies compute and storage, so agree on the tenant count first. Many
small tenants in one runtime need either filters that the application enforces, or Enterprise row policies.
Views in the same runtime don't isolate them, because any API key can query the tables underneath. If tenants
share a source table, keep the copy and the views in a central runtime that tenants can't reach, and give each
tenant's runtime its own view through the `spice.ai` connector.

- Docs: `use-cases/ai/multi-tenant-agents`, `components/data-connectors/spiceai`, `deployment/architectures/sharded`; Enterprise policy at `https://spice.ai/docs/enterprise/features/policy`
- Recipes: `authorization` (v2.2.0+, needs Enterprise)
- Pages: `/use-case/isolated-agent-data-stacks`, `/industry/saas`
- Guides: `/learn/how-to-give-each-ai-agent-its-own-isolated-data-environment`, `/learn/how-to-sandbox-data-access-for-ai-agents`
- Skills: cloud (Management API), terraform

## Accelerated serving layer

**Signals**: an app or dashboard queries Snowflake, Databricks, or S3 directly and is slow; per-query
warehouse cost grows with traffic; latency is fine in a notebook and poor in the product.

**How Spice helps**: keeps the working set (selected tables, columns, or a recent time window) next to the
app and refreshes it on a schedule, by append, or by CDC. The warehouse still does the modeling.

**Check**: the working set must fit on the node's disk or memory. Data is as fresh as the last refresh. The
default `full` refresh rereads the whole table each time, so large tables need `append` or `changes`. Each
replica holds its own copy.

- Docs: `features/data-acceleration`, `features/data-acceleration/data-refresh`, `components/data-accelerators/cayenne`, `reference/performance-tuning`, `use-cases/data/database-cdn`
- Recipes: `cayenne` (v2.0+), `acceleration/data-refresh` (v2.0+), `refresh-data-window` (v2.0+), `sales-bi` (v1.0+), `snowflake` (v1.0+), `databricks` (v1.4.0+)
- Pages: `/platform/sql-federation-acceleration`, `/integrations`
- Guides: `/learn/data-acceleration`, `/learn/database-query-latency-at-scale`, `/learn/how-to-reduce-data-lakehouse-costs-for-agentic-workloads`, `/learn/snowflake-alternatives-for-real-time-sql`

## Search and RAG

**Signals**: an assistant must answer from company data; semantic search misses exact terms, or keyword
search misses meaning; the vector store drifts from the source; results need joining with live tables.

**How Spice helps**: embeds and indexes columns as data refreshes, then runs vector, BM25 full-text, and
hybrid (RRF) search over HTTP, MCP, or SQL, so a query can search and join in one statement.

**Check**: embeddings need a hosted or local model, and the cost to embed the corpus once. For a large
vector corpus, pick the engine first (`components vectors`). For a mature search product with custom
analyzers and relevance tooling, keep the search engine and consider Spice next to it.

- Docs: `features/search`, `features/search/vector-search`, `features/search/full-text`, `features/search/rerank`, `components/embeddings`, `components/vectors`, `use-cases/rag`
- Recipes: `full-text-search` (v2.0+), `search/hybrid` (v1.6+), `search_github_files` (v1.0+), `vectors/s3` (v2.0+)
- Pages: `/platform/retrieval-augmented-generation`
- Guides: `/learn/retrieval-augmented-generation`, `/learn/hybrid-search`, `/learn/how-to-keep-embeddings-in-sync`, `/learn/full-text-search-vs-vector-search`

## AI gateway and AI in SQL

**Signals**: several model providers, each with its own SDK; models need governed access to data; rows need
classifying, extracting, or summarizing in place; models must run locally.

**How Spice helps**: one OpenAI-compatible API over hosted and local models, with data tools, memory, and
tracing. `ai()` calls a model from SQL.

**Check**: most hosted providers other than `openai` are Alpha, so run `components models`. `ai()` sends a
model request for each row, so estimate tokens before running it on a large table. For gateway features
alone (budgets, key management across teams), a dedicated LLM gateway may fit better.

- Docs: `features/large-language-models`, `features/large-language-models/tools`, `features/large-language-models/serving`, `components/models`, `reference/sql/ai`
- Recipes: `ai` (v1.8+), `openai_sdk` (v2.0+), `decisions` (v2.4.0), `llama` (v1.0+)
- Pages: `/platform/llm-inference`, `/feature/ai-model-serving`
- Guides: `/learn/ai-functions-in-sql`, `/learn/llm-inference`, `/learn/llm-tool-calling`

## Text-to-SQL

**Signals**: business users ask data questions in English; an assistant must query tables, not documents.

**How Spice helps**: `/v1/nsql` and the built-in tools give a model the schemas, samples, and a read-only
SQL tool over federated and accelerated datasets. Dataset and column descriptions improve accuracy.

**Check**: accuracy depends on the model and on documented schemas, so test with real questions and known
answers. Spice is the engine, not the chat UI or a BI tool.

- Docs: `features/semantic-model`, `features/large-language-models/tools`, `api/HTTP/post-nsql`
- Recipes: `text-to-sql` (v2.0+), `generative-visualisations` (v2.0+)
- Guides: `/learn/text-to-sql`

## Resilience and caching

**Signals**: the app fails when a database or API does; hand-written invalidation keeps going wrong; the
same queries or API calls repeat.

**How Spice helps**: an accelerated dataset keeps serving its last loaded data while the source is down.
The SQL results cache answers repeated queries, and `refresh_mode: caching` caches HTTP API responses.

**Check**: serving during an outage means serving stale data, so confirm that is acceptable. To cache
rendered pages or arbitrary keys, use Redis or a CDN.

- Docs: `features/caching`, `features/data-acceleration/refresh-modes/caching`, `features/data-acceleration/snapshots`, `use-cases/caching`, `use-cases/data/application-resilence-and-acceleration`
- Recipes: `caching/sql_results` (v2.0+), `caching/accelerator` (v1.10+), `acceleration/snapshots` (v2.4+)
- Guides: `/learn/caching-vs-data-acceleration`, `/learn/cache-invalidation-at-scale`

## Sidecar and edge

**Signals**: reads must be local to the service; the site has poor connectivity; data can't leave the
network; every service needs the same data at low latency.

**How Spice helps**: a single binary or container runs as a sidecar, a service, at the edge, or on-prem. A
central tier can ingest once and feed the sidecars.

**Check**: each instance holds its own copy and refreshes separately unless a central tier feeds it. Local
models need the memory or GPU to run. Native Windows is limited; run it in Docker or WSL.

- Docs: `deployment/architectures`, `deployment/architectures/sidecar`, `deployment/architectures/cluster-sidecar`, `deployment/read-write-separation`, `use-cases/ai/edge-ai`, `reference/system_requirements`
- Recipes: `architectures/sidecar` (v2.4+), `architectures/microservice` (v2.4+), `localpod` (v1.0+)
- Pages: `/feature/edge-to-cloud-deployments`
- Guides: `/learn/sidecar-pattern`, `/learn/sidecar-vs-microservice-architecture`, `/learn/hybrid-data-architecture`

## Data lake query

**Signals**: Parquet, Iceberg, or Delta tables in object storage need SQL without a warehouse; one node
can't scan them fast enough.

**How Spice helps**: queries the tables in place, accelerates the hot part, writes to Iceberg, and spreads
large scans over a cluster.

**Check**: in open source, distributed query is a preview aimed at partitioned lake sources, and distributing
accelerated datasets needs Enterprise. If most of the work is repeated full scans at petabyte scale, or
batch transformation, Trino or Spark is the better core.

- Docs: `features/distributed-query`, `components/data-connectors/iceberg`, `components/data-connectors/delta-lake`, `components/data-connectors/s3`, `use-cases/data/object-store-data-engine`
- Recipes: `distributed` (v2.0+), `catalogs/iceberg` (v1.0+), `delta-lake` (v1.0+), `async-queries` (v2.4+)
- Pages: `/feature/distributed-query`
- Guides: `/learn/apache-iceberg`, `/learn/apache-ballista`, `/learn/trino-alternatives`
