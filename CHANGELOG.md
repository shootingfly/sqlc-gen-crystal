# Changelog

[简体中文](https://shootingfly.github.io/sqlc-gen-crystal/zh/changelog)

## 1.1.0 (2026-12-19)

- The generated module adds `unique_violation?`, `deadlock?` and `lock_timeout?`, which classify a database error, or one of its causes, by its error code on each engine.

## 1.0.0 (2026-11-30)

First release of the Crystal sqlc plugin and the `crsql` command. See the [feature checklist](https://shootingfly.github.io/sqlc-gen-crystal/reference/support) for engine-specific support and open items.

- Initialize projects, generate and format Crystal queries, and check for stale output. Generated code includes typed parameters and results, strict and optional single-row methods, iteration over multiple rows, and transaction helpers.
- PostgreSQL supports database enums and multidimensional arrays, embedded results, sequential batch methods, and native bulk import.
- MySQL supports full authentication over verified encrypted connections, exact decimal values, large packets, and explicit unsigned insert results. Generated queries manage statement lifetimes and avoid automatic replay after disconnects.
- SQLite supports root transaction modes, extended error codes, statement cleanup, and opt-in dynamic values and nanosecond timestamp storage.
- All three engines support query observation and per-statement execution controls. MySQL and SQLite also provide cancellation with engine-specific limits.

### Compatibility and known limits

- crsql follows semantic versioning from 1.0.0. Incompatible changes to the command, configuration, or generated interface are released only in a new major version.

- Verified with Crystal 1.22.3, sqlc 1.31.1, and the driver versions in [release verification](https://github.com/shootingfly/sqlc-gen-crystal/blob/v1.0.0/docs/release-verification.md). SQLite 3.35.0 is the tested minimum. Strict tables require 3.37.0 or later.
- Generated MySQL and SQLite code adapts the driver in the process that loads it. Test direct driver calls along with generated calls before upgrading a driver.
- Some query expressions need explicit casts or a nullability override. PostgreSQL embedded records are conservatively optional. MySQL and SQLite batch and embed generation still lack dedicated integration coverage.
- PostgreSQL has per-statement timeouts. Active cancellation is outstanding. Server cursors, automatic pagination, and end-to-end deadlines are outside the current generated interface.

### Upgrading from an unreleased checkout

Pin the new tool and driver revisions, run `crsql generate`, and review the generated diff. Commit generated code with the corresponding query and schema changes. Run `crsql check`, compile your application, and exercise its queries against a dedicated database before deploying. Updating the executable alone leaves previously generated runtime code in place.
