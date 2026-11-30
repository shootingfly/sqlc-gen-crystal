# 1.0.0 release verification

[简体中文](zh-CN/release-verification.md) · [Documentation](../README.md)

The 2026-11-27 verification used functional baseline `e57c579eb456aa19a14b69facf61a7676dc1b344` with explicit MySQL fixture import encoding. The work happened in the previous repository, [shootingfly/crsql](https://github.com/shootingfly/crsql), where the baseline was `05635936f7614d471c455cb5639477e7fbed616d`; see its [release preparation pull request](https://github.com/shootingfly/crsql/pull/67). The history moved to this repository with the same file contents. The release was renumbered from the planned 0.1.0 to 1.0.0 on 2026-11-30 without code changes; unit checks and the version output were rerun after the change.

Tools were Crystal 1.22.3 and sqlc 1.31.1, with `crystal-db` 0.15.0, `crystal-pg` 0.31.0, `crystal-mysql` 0.18.0, and `crystal-sqlite3` 0.24.0. The principal client was macOS on arm64, with separate Linux containers for PostgreSQL and MySQL.

| Check | Result |
| --- | --- |
| `make check` | 167 examples passed. Formatting and generated output checks passed. |
| `make generate` | Tracked generated examples and the lockfile had no changes. |
| PostgreSQL 16.16 | 71 examples passed. |
| MySQL 8.4.13 and 9.3.0, each with statement and whole-transaction lock-timeout rollback | All four runs passed 98 examples each, including full authentication and certificate verification. |
| SQLite 3.43.2 | 75 examples passed. |
| SQLite 3.35.0 minimum library | 72 passed and three strict-table tests were skipped as expected. |
| Linux x86-64 Alpine client | PostgreSQL 71, MySQL 98, and SQLite 3.53.4 75 examples passed. |
| Optimized command and starter flow | Release build, version output, initialization, generation, and stale-output check passed. |

The Alpine client ran through instruction translation on the arm64 host. The results cover functionality. Workload performance requires separate measurement.

The final documentation review repeated the local unit checks and database matrix. Commands copied from the two [quickstarts](quickstart.md) generated and compiled fresh applications, loaded disposable databases, and printed `Ada` on all three engines. MySQL used full `caching_sha2_password` authentication with certificate and hostname verification. The homepage query, parameter record, transaction, observer, and PostgreSQL bulk import examples also ran successfully.

The initial MySQL 8.4 run found a Unicode round-trip failure in a view. The import client had bound a character cast in the view to `latin1`. Recreating the fixture with `--default-character-set=utf8mb4` fixed the failure and the full suite then passed. The repository workflow and setup instructions use that import setting.

The hosted Checks job for the verification branch could not start because of an account billing or spending limit. The recorded results come from local runs. See the [hosted check record](https://github.com/shootingfly/crsql/actions/runs/45952552593) and [how to reproduce the suites](development.md#integration-tests).

The test matrix is evidence for the listed versions and scenarios. Each adopting application should verify its own workload, schema, and deployment configuration. See the [production checklist](production.md#before-deployment).
