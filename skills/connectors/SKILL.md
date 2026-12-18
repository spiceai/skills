---
name: connectors
description: Configure individual data source connectors in Spice — PostgreSQL, MySQL, S3, Databricks, Snowflake, DuckDB, GitHub, Kafka, and 25+ more. Use this skill whenever the user wants to add a dataset, connect to a specific database or data source, load data from S3 or files, configure connector-specific parameters, understand file formats (Parquet, CSV, PDF, DOCX), or set up hive partitioning. This skill is the reference for the `from:` and `params:` fields in dataset configuration. For cross-source federation, views, and catalogs, see datasets.
---

# Spice Data Connectors

Data Connectors enable federated SQL queries across databases, data warehouses, data lakes, and files. Spice connects directly to your existing data sources and provides a unified SQL interface — no ETL pipelines required. The query planner (built on Apache DataFusion) optimizes and routes queries, including filter pushdown and column projection.

## Version Compatibility

Written for **Spice v2.4.x** (checked against v2.4.5). Check the user's runtime version before recommending configuration:

- **Find it**: `spice version` (CLI and runtime), `spiced --version`, or the image tag (`spiceai/spiceai:<tag>`, Helm `image.tag`). Not the runtime version: `version: v2` in `spicepod.yaml` (manifest schema) or SQL `version()` (DataFusion).
- **Markers**: unmarked content applies to v2.0.0 and later. Later additions are marked `(vX.Y.Z+)`; changes are marked **Removed**, **Deprecated**, **Changed**, or **Breaking in vX.Y.Z**.
- **Older runtime**: don't recommend a newer feature — offer `spice upgrade` or an alternative — and read that release line's docs (see [Documentation](#documentation)). On v1.x, use the [v1.11 docs](https://spiceai.org/docs/v1.11) and the [v2.0 upgrade guide](https://spiceai.org/releases/v2.0-stable#upgrade-guide-from-v1x).
- **Newer runtime**: check the [release notes](https://spiceai.org/releases) for changes after v2.4.5.

| Old | Change | Use instead |
| --- | --- | --- |
| S3 `403` with `InvalidAccessKeyId` or `SignatureDoesNotMatch` | Changed in v2.4.4 (status error code `dataset.auth`; was `dataset.not_found`) | Treat `dataset.auth` as a credential error |
| Debezium change event that fails to decode | Breaking in v2.4.4 (the dataset reports `Error` until a full refresh, a snapshot load, or a restart) | Fix the producer, then run a full refresh, load a snapshot, or restart |
| `${ secrets:… }` in dataset or catalog `params` that does not resolve; empty `file_format` | Breaking in v2.4.3 (the dataset or catalog fails to load; was an empty value) | Define the secret; for an optional value, define it as empty (e.g. `FMT=`); see the [v2.4.3 release notes](https://github.com/spiceai/spiceai/releases/tag/v2.4.3) |
| `col=__HIVE_DEFAULT_PARTITION__/` with `hive_partitioning_enabled: true` | Breaking in v2.4.3 (reads as `NULL`, partition columns are nullable; an existing `mode: file` acceleration fails to refresh) | `WHERE col IS NULL`; `on_schema_change: sync_all_columns` (`refresh_mode: full`) or rebuild the acceleration (`append`/`changes`) |
| File or S3 dataset with no data files, or no file with a dataset column | Breaking in v2.4.3 (refresh fails and the acceleration keeps its last data; a federated query returns an error; was zero rows or `NULL` values) | Correct the path or the column names |
| FTP download that the server reports as failed | Breaking in v2.4.3 (returns an error; was truncated data) | Correct the server-side failure |
| CSV/TSV with `has_header: true` (the default) whose files change column order | Fixed in v2.4.3 (columns bound by position, so values loaded under the wrong column names; now bound by header name) | Upgrade to v2.4.3; `has_header: false` still binds by position ([v2.4.3 release notes](https://github.com/spiceai/spiceai/releases/tag/v2.4.3)) |
| `http`/`https` file dataset whose server redirects to a different private, loopback, or link-local host | Breaking in v2.4.2 (refused; redirects on the dataset's own host still work) | `SPICE_URL_TABLE_ALLOW_PRIVATE_HOSTS=true`; see the [v2.4.2 release notes](https://github.com/spiceai/spiceai/releases/tag/v2.4.2) |
| Snowflake key-pair auth on v2.4.1 | Fixed in v2.4.2 (stuck at `Initializing` with a `CryptoProvider` error) | Upgrade to v2.4.2 |
| `mysql_connection_string` with no pool settings | Breaking in v2.4.1 (1–5 connections, was 10–100; a non-integer or conflicting pool setting fails the dataset) | `mysql_pool_min` / `mysql_pool_max` (now applied with a connection string) |
| MySQL connections held open indefinitely | Changed in v2.4.1 (replaced after `mysql_connection_max_lifetime`, default `5m`) | `mysql_connection_max_lifetime: 0s` to keep them open |
| Iceberg REST catalog that vends a private or loopback storage endpoint (e.g. local Nessie + MinIO) | Breaking in v2.4.1 (refused) | `iceberg_s3_endpoint` and `iceberg_s3_region` in the Spicepod |
| Glue table location `s3a://`, `http://`, `https://` | Breaking in v2.4.1 (rejected) | An `s3://` location |
| URL table fragment with `endpoint`, `allow_http`, access keys, or proxy settings | Breaking in v2.4.1 (rejected) | A dataset with those params; `SPICE_URL_TABLE_ALLOW_PRIVATE_HOSTS=true` for a private proxy |
| HTTP `rate_control_acquire_timeout` unset waits without a limit | Breaking in v2.4.0 (waits up to `client_timeout`); datasets sharing an HTTP origin must use identical rate-control params or fail to load | `rate_control_acquire_timeout: 0` for unbounded, or a duration such as `30s` |
| HTTP response that decodes past 64 MiB at more than 100:1 | Breaking in v2.4.1 (refused) | `Accept-Encoding: identity` in `http_headers` |
| XLSX with cells out of document order; PDF with `LZWDecode` or an indirect `/Filter` | Breaking in v2.4.1 (fails to load) | Re-save or convert the file |
| Parquet, ORC, or document files past the size and nesting limits | Breaking in v2.4.1 (fail to load) | See the [v2.4.1 release notes](https://spiceai.org/releases) |
| `schema_inference` dataset field | Removed in v2.2.0 (fails to load) | Delete it — inference is always on |
| Metadata columns `location`, `last_modified`, `size` | Renamed in v2.0.0 | `_location`, `_last_modified`, `_size` (document tables keep `location`, `content`) |
| ScyllaDB in the default build | Breaking in v2.3.0 | `--features scylladb` build, or Spice.ai Enterprise |
| DynamoDB `ready_lag`, `lag_exceeds_shard_retention_behavior` | Deprecated in v2.2.0 | `dynamodb_replication_ready_lag`, `dynamodb_replication_invalid_checkpoint_behavior` |
| `mongodb_num_docs_to_infer_schema` | Deprecated in v2.2.0 | `mongodb_schema_infer_max_records` |
| `pg_replication_temporary_slot` | Deprecated in v2.2.0 (ignored) | Delete it — slots are always durable |
| `csv_schema_infer_max_records`, `tsv_schema_infer_max_records` | Deprecated in v1.11 | `schema_infer_max_records` |
| `runtime.params.github_max_concurrent_connections` | Deprecated in v2.0 | `runtime.source_rate_control.github_concurrent_connections_limit` |
| `spiceai:` prefix, `spiceai_token`, `spiceai_flight_endpoint` | Legacy aliases, still accepted | `spice.ai`, `spiceai_api_key`, `spiceai_endpoint` |

## Cross-Source Federation

Datasets from different connectors are queryable in one SQL statement — a `postgres:` table joined to
an `s3://` Parquet prefix joined to a `snowflake:` table. Without acceleration, each query reads
directly from the underlying sources with filter pushdown and column projection. For the federation
model, views, and catalogs, see datasets.

## Basic Dataset Configuration

```yaml
datasets:
  - from: <connector>:<identifier>
    name: <dataset_name>
    params:
      # connector-specific parameters
    acceleration:
      enabled: true # optional: enable local materialization
```

## Supported Connectors

Statuses are for v2.4.x; several were promoted in v2.3, so check the
[connector list](https://spiceai.org/docs/components/data-connectors) for the user's line.

### Databases

| Connector     | From Format             | Status                        |
| ------------- | ----------------------- | ----------------------------- |
| PostgreSQL    | `postgres:schema.table` | Stable (native WAL CDC; also Amazon Redshift) |
| MySQL         | `mysql:schema.table`    | Stable (native binlog CDC v2.2.0+) |
| DuckDB        | `duckdb:database.schema.table` | Stable                 |
| DynamoDB      | `dynamodb:table`        | Stable (with Streams)         |
| Azure Cosmos DB | `cosmosdb:database.container` | Release Candidate      |
| MS SQL Server | `mssql:database.schema.table` | Beta                    |
| MongoDB       | `mongodb:collection`    | Stable (Change Streams)       |
| ClickHouse    | `clickhouse:db.table`   | Alpha                         |
| Oracle        | `oracle:schema.table`   | Release Candidate             |
| ScyllaDB      | `scylladb:table`        | Alpha (Spice.ai Enterprise; see below) |

### Data Warehouses

| Connector               | From Format                       | Status            |
| ----------------------- | --------------------------------- | ----------------- |
| Databricks              | `databricks:catalog.schema.table` | Stable (`mode: delta_lake`, `sql_warehouse`, or `spark_connect`, the default) |
| Snowflake               | `snowflake:DB.SCHEMA.TABLE`       | Release Candidate |
| Spark                   | `spark:db.table`                  | Beta              |

### Data Lakes & Object Storage

| Connector    | From Format                  | Status            |
| ------------ | ---------------------------- | ----------------- |
| S3           | `s3://bucket/path/`          | Stable            |
| Delta Lake   | `delta_lake:/path/to/delta/` | Stable            |
| File (local) | `file:./path/to/data`        | Stable            |
| Iceberg      | `iceberg:https://<catalog>/v1/namespaces/<ns>/tables/<table>`, or a table root `iceberg:s3://bucket/db/table` (v2.4.0+, no catalog) | Stable (read+write) |
| DuckLake     | `ducklake:table`             | Beta              |
| Azure BlobFS | `abfs://container/path/`     | Alpha             |
| Google Cloud Storage | `gs://bucket/path/`  | Alpha             |
| AWS Glue     | `glue:db.table`              | Stable            |

### Other Sources

| Connector    | From Format                           | Status            |
| ------------ | ------------------------------------- | ----------------- |
| Spice.ai     | `spice.ai/<org>/<app>/datasets/<name>` | Stable           |
| Dremio       | `dremio:source.table`                 | Stable            |
| GitHub       | `github:github.com/owner/repo/issues` | Stable            |
| Git          | `git:https://host/owner/repo.git@<ref>` | Release Candidate |
| GraphQL      | `graphql:https://host/graphql`        | Release Candidate |
| ADBC         | `adbc:table`                          | Stable            |
| FlightSQL    | `flightsql:catalog.schema.table`      | Stable            |
| ODBC         | `odbc:path.to.table`                  | Beta (Spice.ai Enterprise) |
| SharePoint   | `sharepoint:drive:<name>/path:/<folder>` | Beta           |
| FTP/SFTP     | `sftp://host/path/`                   | Alpha             |
| HTTP/HTTPS   | `https://url/path/data.csv`           | Stable            |
| Hugging Face (v2.4.0+) | `hf://datasets/<owner>/<repo>/<path>/` | Alpha      |
| Kafka        | `kafka:topic`                         | Beta              |
| Debezium CDC | `debezium:topic` (Kafka), `cdc:name` (HTTP push, v2.2.0+) | Alpha |
| Elasticsearch | `elasticsearch:index`                | Alpha (Spice.ai Enterprise) |
| IMAP         | `imap:<email_address>`                | Alpha             |
| localpod     | `localpod:dataset`                    | Stable            |
| SMB          | `smb://host/share/path/`              | Alpha             |
| NFS          | `nfs://host/path/`                    | Alpha (Spice.ai Enterprise) |

Spice.ai Enterprise connectors are not in the default OSS build ([Distributions](https://spiceai.org/docs/reference/distributions)).

## Common Examples

### PostgreSQL

```yaml
datasets:
  - from: postgres:public.users
    name: users
    params:
      pg_host: localhost
      pg_port: 5432
      pg_user: ${ env:PG_USER }
      pg_pass: ${ env:PG_PASS }
    acceleration:
      enabled: true
```

### MySQL with Native CDC (v2.2.0+)

`refresh_mode: changes` snapshots the table, then streams committed inserts, updates, and deletes
from the binary log (`binlog_format=ROW`) into the accelerator — no Kafka, no Debezium.

```yaml
datasets:
  - from: mysql:mydb.orders
    name: orders
    params:
      mysql_host: localhost
      mysql_db: mydb
      mysql_user: replicator
      mysql_pass: ${ secrets:mysql_pass }
    acceleration:
      enabled: true
      engine: cayenne
      mode: file
      refresh_mode: changes
      primary_key: id # before v2.4.0 (or on a non-Cayenne engine), also `on_conflict: {id: upsert}`
```

`primary_key` and an `on_conflict` upsert on that key (the map above) are required on every upsert-capable engine (`duckdb`,
`sqlite`, `cayenne`, `postgres`, `turso`) — startup fails fast without them; append-only `arrow` is
exempt. **Changed in v2.4.0-rc.1**: `cayenne` accepts `primary_key` alone (`on_conflict` is deprecated). A file-backed accelerator persists the resume position in its `spice_sys_mysql_binlog`
sidecar, so a restart resumes without re-snapshotting. Delivery is at-least-once (the upsert absorbs
replays). With GTID enabled on the source, the position is a GTID set that survives a failover.

### S3 with Parquet

```yaml
datasets:
  - from: s3://my-bucket/data/sales/
    name: sales
    params:
      file_format: parquet
      s3_region: us-east-1
    acceleration:
      enabled: true
      engine: cayenne
```

With `refresh_mode: changes` and `s3_changes_queue_url` (v2.4.0+), an accelerated S3 prefix loads new
objects as SQS delivers S3 event notifications; the queue must serve only that dataset, and a periodic
listing (`s3_changes_backfill_interval`, default `1h`) catches missed events. See
[event-driven refresh](https://spiceai.org/docs/components/data-connectors/s3#event-driven-refresh-with-sqs).

### GitHub Issues, Reviews, Releases (v2.3.0+)

Paths under `github:github.com/{owner}/{repo}/…` (and owner/login scoped tables). Every table returns
an `owner` column, and repository-scoped tables also return `repo`, so a multi-repo `UNION ALL` stays
separable. v2.3.0 adds:

| Path | Rows |
| --- | --- |
| `…/reviews` | One per PR review (`state`, `author`, `submitted_at`, `commit_sha`) |
| `…/review_threads` | Resolvable threads (`is_resolved`, `is_outdated`, `path`, `resolved_by`) |
| `…/releases` / `…/release_assets` | Releases and downloadable assets |
| `…/milestones` | Milestones (`due_on`, `progress_percentage`) |
| `…/repo` | One row of repository metadata |
| `github.com/{owner}/repos` | Every repository an owner has |
| `github.com/{login}/user` | Public profile for one login |

`pulls` gains draft/merge-queue/review-decision columns (e.g. `is_draft`, `mergeable`,
`review_decision`, `status_check_rollup`, `base_ref`, `head_sha`, …), and large repos no longer fail
with `Resource limits for this query exceeded`.

```yaml
datasets:
  - from: github:github.com/spiceai/spiceai/issues
    name: spiceai.issues
    params:
      github_token: ${ secrets:GITHUB_TOKEN }
      github_query_mode: search # push created_at filters to the GitHub Search API
    time_column: created_at # required by refresh_mode: append and refresh_data_window
    acceleration:
      enabled: true
      refresh_mode: append
      refresh_check_interval: 24h
      refresh_data_window: 14d

  - from: github:github.com/spiceai/spiceai/reviews
    name: spiceai.reviews
    params:
      github_token: ${ secrets:GITHUB_TOKEN }
```

### Local File

```yaml
datasets:
  - from: file:./data/sales.parquet
    name: sales
```

### HTTP JSON API Response Cache (v2.2.1+)

A dynamic JSON API dataset keeps origin responses in its own per-dataset, size-bounded cache (unbounded
before v2.2.1).

```yaml
datasets:
  - from: https://api.example.com/v1/items
    name: items
    params:
      response_cache_max_size_bytes: 16777216 # default 67108864 (64 MiB); 0 disables
      response_cache_fallback_ttl: 5m # only for an origin sending no Cache-Control at all
```

The byte value must be a whole number (`64MiB` is rejected at load). The origin's `Cache-Control`
always wins (`no-store`, `no-cache`, `private` are never retained); structured HTTP files skip it.

**ScyllaDB — Breaking in v2.3.0:** out of the default open source `spiced` build (like ODBC). Build
with `--features scylladb` / `make install-scylladb`, or use a Spice.ai Enterprise distribution. On a
build without it, a `scylladb:` dataset fails to load and names the missing feature.

**BigQuery (via ADBC):** use `from: adbc:<table>` with `adbc_driver: bigquery`. v2.3.0 runs more
shapes as one BigQuery job (temporal expressions, recursive CTEs, correlated subqueries, window
aggregates, multi-dataset same-project queries) and cancels the job when the client goes away. See
[ADBC / BigQuery](https://spiceai.org/docs/components/data-connectors/adbc).

**Databricks:** the connector accepts Unity Catalog streaming tables and views (v2.3.0+).

## File Formats

File-based connectors (S3, ABFS, GCS, HTTP/S, FTP/SFTP, SMB, NFS, local `file:`) support:

| Format         | `file_format` | Status | Type       |
| -------------- | ------------- | ------ | ---------- |
| Apache Parquet | `parquet`     | Stable | Structured |
| CSV            | `csv`         | Stable | Structured |
| JSON           | `json`        | Stable | Structured |
| Apache ORC (v2.4.0+) | `orc`   | —      | Structured |
| Markdown       | `md`          | Stable | Document   |
| Text           | `txt`         | Stable | Document   |
| PDF            | `pdf`         | Beta   | Document   |
| Microsoft Word | `docx`        | Alpha  | Document   |
| Microsoft Excel | `xlsx`       | Alpha  | Document   |
| PowerPoint     | `pptx`        | Alpha  | Document   |

Also `tsv` and `jsonl` (see the File Formats reference).

### Document Formats

Document files (md, txt, pdf, docx, xlsx, pptx) produce one row per file with `location` and `content` columns (not `_location`):

```yaml
datasets:
  - from: file:docs/decisions/
    name: my_documents
    params:
      file_format: md
```

```sql
SELECT location, content FROM my_documents LIMIT 5;
```

### Hive Partitioning

```yaml
datasets:
  - from: s3://bucket/data/
    name: partitioned_data
    params:
      file_format: parquet
      hive_partitioning_enabled: true
```

```sql
SELECT * FROM partitioned_data WHERE year = '2024' AND month = '01';
```

## Dataset Naming

- `name: foo` creates `spice.public.foo`
- `name: myschema.foo` creates `spice.myschema.foo`
- Use `.` to organize datasets into schemas

## Verify a New Dataset

After adding or changing a dataset (`spice run` reloads `spicepod.yaml`), confirm it serves rows
before building on it. `spice validate` only checks syntax; it passes with a wrong path or host.

```bash
curl -s http://127.0.0.1:8090/v1/ready                  # "ready"; 503 "not ready" while loading or failing
curl -s 'http://127.0.0.1:8090/v1/datasets?status=true' # this dataset should show "status": "Ready"
curl -s -X POST http://127.0.0.1:8090/v1/sql -H 'Content-Type: text/plain' -d 'SELECT * FROM my_dataset LIMIT 1'
```

A dataset with `"status": "Error"` has an `error_message` (path or format matching no files, a missing
secret, an unreachable host); fix that first. setup's `spice-local.sh verify <dir> --dataset my_dataset`
runs all three checks.

## Documentation

These `/docs/...` links open the newest release. For the user's line, use `https://spiceai.org/docs/v2.3/<path>`;
if that line is a 404 (v2.4 today), it is the newest, so drop the version. The [Markdown for v2.4](https://github.com/spiceai/docs/tree/trunk/website/versioned_docs/version-2.4.x)
and every other line stays at a fixed path. Don't cite `/docs/next/`: it is unreleased.

- **Docs**: [Data connectors](https://spiceai.org/docs/components/data-connectors), [Datasets reference](https://spiceai.org/docs/reference/spicepod/datasets), [File formats](https://spiceai.org/docs/reference/file_format), [Data accelerators](https://spiceai.org/docs/components/data-accelerators)
- **Recipes**: [PostgreSQL](https://github.com/spiceai/cookbook/tree/trunk/postgres/connector) (v1.0+), [MySQL](https://github.com/spiceai/cookbook/tree/trunk/mysql/connector) (v1.0+), [S3](https://github.com/spiceai/cookbook/tree/trunk/s3) (v1.0+), [Snowflake](https://github.com/spiceai/cookbook/tree/trunk/snowflake) (v1.0+), [Databricks](https://github.com/spiceai/cookbook/tree/trunk/databricks) (v1.4.0+), [Kafka](https://github.com/spiceai/cookbook/tree/trunk/kafka) (v1.6.0+)
- **Use cases and guides**: [Query across sources](https://spice.ai/use-case/query-across-sources), [Integrations](https://spice.ai/integrations), [SQL federation](https://spice.ai/learn/sql-federation), [Agents and multiple databases](https://spice.ai/learn/how-to-connect-ai-agents-to-multiple-databases)
- **Cloud and Enterprise**: [Data connectors](https://spice.ai/docs/building-blocks/data-connectors)
