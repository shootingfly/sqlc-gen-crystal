# 1.0.0 发布验证

[English](../release-verification.md)

## 验证对象

- 日期：2026-11-27。
- 功能代码基线：`e57c579eb456aa19a14b69facf61a7676dc1b344`。验证在旧仓库 [shootingfly/crsql](https://github.com/shootingfly/crsql) 中完成，当时的提交为 `05635936f7614d471c455cb5639477e7fbed616d`；历史迁移到本仓库后文件内容不变。
- 本次调整仅涉及测试结构导入字符集及文档；未修改生成逻辑、运行时代码或锁定依赖。重新生成后，已提交示例无差异。
- 客户端为 macOS arm64，Crystal 1.22.3、sqlc 1.31.1；PostgreSQL 和 MySQL 使用独立 Linux 容器，SQLite 使用实际原生库。
- 另在 Linux x86_64 Alpine 容器中补跑三库集成测试，使用 Crystal 1.22.3；该容器在 arm64 主机上经指令转译运行，结果用于功能验证，不用于性能结论。
- 依赖采用 `shard.lock`：`crystal-db` 0.15.0、`crystal-pg` 0.31.0、`crystal-mysql` 0.18.0、`crystal-sqlite3` 0.24.0。

## 结果

| 检查 | 结果 |
| --- | --- |
| `make check` | 167 项通过，格式和生成文件一致性检查通过 |
| `make generate` | 成功，生成示例无差异 |
| PostgreSQL 16.16：`make integration` | 71 项通过 |
| MySQL 8.4.13：锁等待超时仅回滚语句 | 98 项通过 |
| MySQL 8.4.13：锁等待超时回滚整个事务 | 98 项通过 |
| MySQL 9.3.0：锁等待超时仅回滚语句 | 98 项通过 |
| MySQL 9.3.0：锁等待超时回滚整个事务 | 98 项通过 |
| SQLite 3.43.2：`crystal spec spec/sqlite` | 75 项通过 |
| SQLite 3.35.0：最低版本 | 72 项通过，3 项严格表相关测试按版本要求跳过 |
| Linux 客户端 → PostgreSQL 16.16 | 71 项通过 |
| Linux 客户端 → MySQL 8.4.13：锁等待超时回滚整个事务 | 98 项通过，包含完整认证和证书校验 |
| Linux 客户端 → SQLite 3.53.4 | 75 项通过 |
| 发布优化构建 | `crystal build src/cli.cr --release` 成功，版本输出为 `1.0.0`（2026-11-30 改版本号后复验） |
| 发布构建首次使用 | 在独立空目录执行 `init`、`generate`、`check` 全部通过 |

MySQL 每组均执行完整 `spec/mysql`，设置了测试证书目录，包含完整认证、证书信任、主机名校验、取消控制链路、真实死锁、锁等待、结果丢失后不重放及语句释放测试。两种事务模式通过服务器实际的 `@@innodb_rollback_on_timeout` 值核对，未依赖测试跳过。

SQLite 最低版本由 `spec/support/sqlite_minimum.sh` 构建并验证源码摘要，测试前实际加载的库版本确认为 3.35.0。3 项跳过仅对应要求 SQLite 3.37 或更新版本的严格表和严格表动态值；其余测试照常执行。

文档收尾时重新运行了本地基础检查和三库实库矩阵。从中英文[快速入门](quickstart.md)复制代码，在全新应用和专用数据库中运行，三库均成功输出 `Ada`。MySQL 使用 `caching_sha2_password` 完整认证及证书和主机名校验。首页查询、参数记录、事务、观测和 PostgreSQL 批量导入示例也已实际运行。

## 本次发现及修复

第一次运行 MySQL 8.4 时，复杂视图测试读取中文得到 `??`。`SHOW CREATE VIEW` 证明，容器内 MySQL 客户端默认以 `latin1` 导入结构，使视图中的 `CAST(... AS CHAR)` 固定为 `latin1`；该转换在服务器内已丢失中文。

自动检查和 MySQL 测试文档现统一使用 `mysql --default-character-set=utf8mb4` 导入结构。重新创建测试库并导入后，视图字符集为 `utf8mb4`，原有失败测试及完整测试集通过。未通过修改断言、跳过测试或更改驱动默认字符集绕过问题。

## 复验方法

仅使用专用测试库；结构导入及测试会创建对象或删除示例表数据。

```sh
make check
make generate
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f examples/postgresql/schema.sql
mysql --default-character-set=utf8mb4 -h127.0.0.1 -P13306 -uroot crsql_test < examples/mysql/schema.sql
make integration
MYSQL_TLS_DIR=/path/to/disposable-test-certificates make integration-mysql
make integration-sqlite
git diff --exit-code -- examples shard.lock
```

运行前设置 `DATABASE_URL`、`MYSQL_DATABASE_URL`；MySQL 地址须与导入命令的端口一致。完整认证使用 `spec/support/mysql_tls.sh` 生成的临时证书，服务器须加载对应服务器证书，管理账号须能创建和清理测试账号。分别使用 MySQL 8.4、9.3 和两种 `innodb_rollback_on_timeout` 设置重复 MySQL 测试；切换配置并重启服务器后先查询实际值。

最低 SQLite 的构建、摘要与版本检查步骤见自动检查配置；macOS 除 `LIBRARY_PATH` 外还需设置 `DYLD_LIBRARY_PATH` 指向构建目录，Linux 使用 `LD_LIBRARY_PATH`。

## 发布判断与范围

上述矩阵和 Linux 补充验证全部通过，未发现剩余代码或功能发布阻断问题。补齐本次字符集修复及发布文档后，满足首个版本的发布验证条件。2026-11-30 将计划中的 `0.1.0` 改为 `1.0.0` 发布，代码未变，改号后复跑了单元检查和版本输出。自 1.0.0 起遵循语义化版本。

本记录覆盖锁定工具、依赖及上述数据库版本，不代表所有兼容版本、应用查询和部署环境都已经验证。尚未进行业务级持续负载、长期运行或用户生产流量验证。生产接入应固定版本，审核生成代码，并对实际业务查询运行应用级实库测试。

GitHub 最近的自动检查因账户付款或额度限制未启动，不能视为代码失败，也不能声称远端检查已通过。本次记录提供本地补跑证据；恢复账户检查后仍应让自动检查正常运行。发布说明见[版本变更](CHANGELOG.md)。
