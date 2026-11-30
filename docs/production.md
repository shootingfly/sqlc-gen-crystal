# Production guide

[简体中文](zh-CN/production.md) · [Documentation](../README.md)

Use this guide to integrate crsql into an application you deploy. Start with the [feature checklist](features.md) and [tested versions](release-verification.md), then validate the application's own queries, driver configuration, schema, and load profile.

[Deployment checklist](#before-deployment) · [Transactions](#own-connections-and-transactions) · [Query observation](#observe-query-behavior) · [Troubleshooting](#diagnose-common-failures)

## Before deployment

- [ ] Pin the crsql revision, sqlc and Crystal versions, and driver dependencies. Commit the lockfile and generated queries. Compile using the same driver and native library versions you deploy.
- [ ] Apply schema changes through your migration tooling. Check that queries from the old and new application builds both work during a rolling deploy, including startup and rollback.
- [ ] Run `crsql check`, build the application, and test its actual queries in a dedicated database with the deployed engine and settings. Exercise null values and empty results, decimal and identifier limits, date and timezone conversions, and expected conflicts.
- [ ] Test transaction failure, connection loss, and the application's timeout and retry behavior. In MySQL and SQLite, include direct driver calls made by the same process because generated code adapts the driver.
- [ ] Exercise representative concurrency and result sizes. Check pool saturation, lock waits, error rates, and memory use. Roll out with a small amount of traffic and monitor query latency by name.

Keep generation tools in the build environment. A typical verification job runs `shards install --frozen`, `crsql check`, the application's build, and its integration tests. Use [sqlc vet](https://docs.sqlc.dev/en/v1.31.1/howto/vet.html) for configured upstream query checks.

## Own connections and transactions

Use `App::Store.open` for work scoped to one block. It closes the pool when the block exits. For a long-running service, create the pool at startup, close it at shutdown, and pass it to `App::Store::Queries.new(db)`. Review checkout timeouts and size the pool against the database's total connection budget.

```crystal
queries.transaction do |tx|
  tx.create_author(name: "Ada", bio: nil)
  tx.transaction do |nested|
    nested.create_author(name: "Grace", bio: nil)
  end
end
```

A nested block uses a savepoint on the same connection. Calls that belong to the unit of work should go through `tx` or `nested`. To attach to a transaction you already manage, use `queries.with_transaction(transaction)` or `App::Store::Queries.new(transaction)`. Pass the transaction object so crsql can preserve its scope. Treat a transaction-bound query object as invalid after that transaction ends.

Keep transactions short and avoid network calls or messages in retryable blocks. Apply external side effects after commit or coordinate them through a transactional outbox. Iteration over results keeps its connection until cleanup. Use a bounded page query if the application cannot hold the connection for the full traversal. See [iteration and connection lifetime](queries.md#iteration-and-connection-lifetime).

## Choose execution controls

| Engine | Mechanism | Operational boundary |
| --- | --- | --- |
| PostgreSQL | Temporary server `statement_timeout` | Additional round trips and a transaction or savepoint. Active cancellation is not exposed. |
| MySQL | Server `max_execution_time` for qualifying reads, optional cancellation | Cancellation uses a separate connection that must reach the same server. Lock waits and business connection transport have separate limits. |
| SQLite | Native progress callback | The callback cannot interrupt every lock wait or native call. Configure `busy_timeout` separately. |

Use `with_timeout` on a derived query object for a per-statement limit. Configure pool wait and transport limits through the driver or deployment where applicable. An application request deadline can bound caller behavior, while the database statement can still finish. A timeout or cancellation is insufficient evidence that a write had no effect. See [PostgreSQL](postgresql.md#timeouts), [MySQL](mysql.md#timeout-and-cancellation), and [SQLite](sqlite.md#timeout-cancellation-and-recovery).

## Recover after a failed write

| Symptom | Action |
| --- | --- |
| Connection drops during a write or commit | Treat the outcome as unknown. Look up the business key or application idempotency key in a fresh transaction before retrying. |
| MySQL deadlock or a lock timeout that rolls back the whole transaction | Exit the invalid transaction and rerun the whole unit if the operation is safe to retry. Re-read inputs that depend on database state. |
| SQLite extended code `517` | End the transaction and retry the full operation with a fresh snapshot. Repeating the statement or opening a savepoint keeps the old snapshot. |
| Constraint failure | Handle the invalid input or business conflict. |
| Missing row from a strict query | Use the optional method if absence is expected. Both forms raise on duplicate rows. |

Use a bounded retry policy specific to the engine and operation. Capture the original exception type and engine error code. See [MySQL recovery](mysql.md#handle-deadlocks-and-disconnects) and [SQLite recovery](sqlite.md#timeout-cancellation-and-recovery).

## Observe query behavior

```crystal
observer = App::Store::QueryObserver.new do |event|
  Log.info &.emit("Query completed",
    query_name: event.query_name,
    duration_ms: event.duration.total_milliseconds,
    error_type: event.error.try(&.class.name))
end

App::Store.open(ENV["DATABASE_URL"], observer: observer) do |queries|
  queries.get_author?(id: 1_i64)
end
```

Use the original query name for metrics. The observer receives one event per generated call, after cleanup, with the same exception that the call raises. The duration includes pool wait, conversion, result handling, and any iteration callback. It excludes the observer itself and the surrounding transaction's eventual commit. Batch and import calls each report a single event. Keep callbacks short because they run synchronously. Record the exception class or structured code rather than raw database messages that may contain input values. Parameter-record overloads use the same query name and emit one event. A successful event can represent an empty result or an early exit. `with_observer(nil)` detaches the callback from the derived query object. Observer exceptions are isolated from query results and errors. See the [runnable PostgreSQL observer example](../examples/postgresql/observe.cr).

## Diagnose common failures

| Symptom | First check |
| --- | --- |
| `sqlc was not found` or the plugin cannot start | Check `sqlc version` and `crsql --version` in the build job. See [tool setup](quickstart.md#tool-setup). |
| `crsql check` reports stale output | Run `crsql generate` with the pinned versions and the same configuration path, then review and commit the output. |
| A result fails to decode or unexpectedly contains null | Inspect the generated type and the actual column or expression. Add a cast or `nullable_results` if the analyzer needs more information. |
| MySQL text appears as question marks | Check schema import encoding, connection encoding, and the actual table or view definition. If values are already lost in storage, fix the import and restore the source data. |
| SQLite cannot open a file or reports missing tables | Check the process working directory, file path, and access permissions. Confirm the schema was installed into that file. |
| The pool stays busy | Look for long transactions and open results. Check observer durations and pool wait against database execution time. |

## Upgrade or roll back

Run generation with the candidate versions and review changes in names, types, nullability, and runtime helpers. Keep compatible schema migrations separate from changes that break old query code. Run the rollout checks with both builds before deployment. To roll back application code, restore the application and its generated queries together, against a schema compatible with that build. Follow your migration rollback process if the database must also change. See [release notes](../CHANGELOG.md).
