# Where Spice Doesn't Fit

Test the scenario against these before giving a verdict. Written for Spice v2.4.x: confirm anything that
decides the answer with `spice-docs.sh` and the docs for the user's version.

## Not a fit

| The core need | Why | What fits |
| --- | --- | --- |
| The primary transactional database for an application | Spice reads from a system of record; it doesn't replace one. v2.4 has [serializable transactions on Cayenne tables](https://spiceai.org/docs/components/data-accelerators/cayenne#transactions) for specific write paths, not a general OLTP store: the whole transaction is one SQL request with one write per table and no deletes, conflicts are the client's to retry, and only PostgreSQL gets write-back | PostgreSQL, MySQL, DynamoDB |
| BI over years of modeled history | A warehouse co-locates and pre-computes it ([SQL federation vs ETL](https://spice.ai/learn/sql-federation-vs-etl)) | Snowflake, BigQuery, Databricks; Spice can serve the hot subset |
| Heavy multi-step transformation, data quality checks, backfills | Spice views are SQL, not a pipeline with lineage and orchestration ([when ETL still fits](https://spice.ai/learn/zero-etl)) | dbt, Spark, Airflow; Spice can serve the result |
| Event-time windows, stream joins, exactly-once stream processing | Spice ingests streams into tables and queries them; it isn't a stream processor | Flink, Kafka Streams; Spice can query the output |
| Training or fine-tuning models | Spice runs inference and calls hosted models | A training platform; serve the model through Spice |
| Agent orchestration, prompt chains, a chat UI | Spice supplies data, search, models, and tools, not the workflow | LangChain, LlamaIndex, or an agent SDK, calling Spice |
| Backup, or a point-in-time archive of the source | A replica copies deletions and corruption too ([analytics replicas](https://spice.ai/learn/analytics-replica-operational-data)) | Database backups, object storage |
| One source that is already fast enough | Another runtime adds cost and no benefit | An index, a read replica, or nothing |

## Partial fit: name the gap

| Situation | What to say |
| --- | --- |
| A source has no connector | Options in order: land it in object storage or a supported database; reach it over ODBC (Enterprise), ADBC, HTTP, or GraphQL; ask for it in [spiceai/spiceai issues](https://github.com/spiceai/spiceai/issues) |
| The connector is Beta or Alpha | Name the status. Reasonable for a trial; for a critical path, test it on their data first |
| CDC from a source without a native path | Debezium over Kafka, or Debezium pushing to `cdc:` over HTTP, both Alpha. Otherwise `append` refresh on a reliable `updated_at` column, which misses hard deletes |
| CDC from a source with one | Read the Limitations section of its page under `features/cdc`. For example, MySQL replication stops on an XA transaction that touches a replicated table, and `refresh_sql` can't filter rows in `changes` mode |
| Kafka is the source | Beta, JSON only, and append-only into an acceleration. The v2.4 connector page lists only deprecated engines, while the [recipe](https://github.com/spiceai/cookbook/tree/trunk/kafka) uses `cayenne`: test that pairing. [Maintained aggregates](https://spiceai.org/docs/components/data-accelerators/cayenne#maintained-aggregates) need `changes` mode, so they don't keep rollups current over Kafka data |
| Reads must see their own writes immediately | Accelerated data trails the source. Read from the source for that path, or leave the dataset federated and send `cache-control: no-cache` |
| The hot dataset doesn't fit on one node | Cayenne has [one writer per table](https://spiceai.org/docs/components/data-accelerators/cayenne/deployment), and the docs' estimates put storage at 25-50% of the raw size plus room for compaction. Narrow it with `refresh_sql` or a time window, shard it, or use distributed acceleration (Enterprise) |
| The source schema changes often | The default keeps the startup schema. `on_schema_change` adopts changes for some connectors, not for MySQL CDC |
| Different users, tenants, or agents may see different rows or columns | Enterprise Cedar policies, with callers identified by OIDC sign-in ([OIDC authentication](https://spice.ai/docs/enterprise/features/authentication) is in preview). In open source, an API key is read-only or read-write but reaches every dataset and view in its runtime, and the source's own row-level security doesn't carry over to a copy. A view for each tenant is therefore a convenience, not a boundary: run a runtime for each audience, or have the application build the queries and keep the key. When tenants share a table, each runtime's CDC copy would hold every tenant's rows, so keep the copy and one view per tenant in a central runtime, and give each tenant's runtime only its view through the [`spice.ai` connector](https://spiceai.org/docs/components/data-connectors/spiceai) |
| Writes to the source through Spice | Support varies by connector and statement. Check [data ingestion](https://spiceai.org/docs/features/data-ingestion) and the connector's page |
| High availability | Open source can run replicas, each with its own copy, and preview clusters with more than one scheduler. Managed failover and an SLA are Cloud or Enterprise |

## Editions

Say which edition the scenario needs and the single requirement that decides it. Pages:
[editions compared](https://spice.ai/docs/enterprise), [distributions](https://spice.ai/docs/enterprise/getting-started/distributions),
[pricing](https://spice.ai/pricing).

| Edition | Choose it when |
| --- | --- |
| Open source (Apache 2.0) | Self-hosted, API-key auth, community support. Covers federation, acceleration, CDC, search, models, and MCP |
| Spice Cloud | Managed hosting, a Management API, a project for each tenant, monitoring. SOC 2 Type II |
| Spice.ai Enterprise | Self-hosted with Cedar policy, OIDC, distributed acceleration, the Kubernetes operator, an SLA, or the ODBC, Elasticsearch, ScyllaDB, or NFS connectors |

Don't quote prices from memory; link the pricing page.

## Compared with other tools

Compare on the user's workload. Sources: [How Spice compares](https://spiceai.org/docs/comparison) (a summary
whose rows can trail the release) and the guides below, which state limits for Spice too.

| Instead of | Choose Spice when | Choose the other when | Guide |
| --- | --- | --- | --- |
| Trino, Presto, Dremio | Many small, low-latency queries from apps or agents; CDC; search or models in the same runtime | A central team runs large ad hoc scans on a shared cluster, or needs its larger operator community | [Trino alternatives](https://spice.ai/learn/trino-alternatives) |
| ClickHouse, Druid, Pinot | Data stays in several sources and you want copies kept current without building ingestion | One very large event table with high ingest and aggregation is the whole problem | [Query engines for real-time AI analytics](https://spice.ai/learn/best-query-engines-for-real-time-ai-analytics) |
| DuckDB | A service for many clients, with refresh, CDC, and auth | One process or an analyst works on local files | [DataFusion vs DuckDB](https://spice.ai/learn/apache-datafusion-vs-duckdb) |
| Snowflake, Databricks | Serving a hot subset to apps or agents | Modeling, governance, and BI over all the history | [Snowflake alternatives](https://spice.ai/learn/snowflake-alternatives-for-real-time-sql) |
| Elasticsearch, a vector database | Search has to join live tables, or the sync job is the problem | Search is the product and needs deep relevance tuning | [Full-text vs vector search](https://spice.ai/learn/full-text-search-vs-vector-search) |
| Redis, a hand-built cache | Queries vary, or invalidation is the problem | Single-key lookups, sessions, counters, rendered responses | [Caching vs acceleration](https://spice.ai/learn/caching-vs-data-acceleration) |
| Spark | Interactive queries and serving | Large batch transformation | [FAQ](https://spiceai.org/docs/faq) |
| Debezium and Kafka | PostgreSQL, MySQL, MongoDB, or DynamoDB changes only need to reach a queryable copy | Many consumers need the event stream itself | [Change data capture](https://spice.ai/learn/change-data-capture) |
