---
description: 从源码构建 crsql，用真实数据库跑测试、测性能，并了解代码结构。
---

# 参与开发

需要 Crystal 和 sqlc，版本见[测试过的版本](/zh/reference/support#tested-versions)。

```sh
git clone https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
shards install --frozen
make check
```

`make check` 会编译命令、运行单元测试和命令测试，并检查格式和生成的示例。它不需要数据库。

改了生成器之后，运行 `make generate`，把 `examples/` 里的变化一起提交。改了和数据库打交道的代码，还要跑对应数据库的测试。

## 数据库测试

请用专门的测试库，测试会写入和删除数据。

| | 准备 | 运行 |
| --- | --- | --- |
| PostgreSQL | 导入表结构，设置 `DATABASE_URL` | `make integration` |
| MySQL | 导入表结构，设置 `MYSQL_DATABASE_URL` 和 `MYSQL_TLS_DIR` | `make integration-mysql` |
| SQLite | 不用准备 | `make integration-sqlite` |

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f examples/postgresql/schema.sql
mysql --default-character-set=utf8mb4 crsql_test < examples/mysql/schema.sql
```

### MySQL 证书

登录测试要求服务器使用测试证书。先生成证书，用它启动服务器，再让 `MYSQL_TLS_DIR` 指向这个目录：

```sh
sh spec/support/mysql_tls.sh /path/to/test-certs
```

这些测试会创建并清理账号，所以需要管理员权限。锁相关的测试会读取 `performance_schema.data_lock_waits` 和 `performance_schema.threads`。完整的环境配置见 [Checks 工作流](https://github.com/shootingfly/sqlc-gen-crystal/blob/main/.github/workflows/ci.yml)。

### 最低版本的 SQLite

crsql 从 SQLite 3.35.0 开始支持。下面从源码编译这个版本：

```sh
sh spec/support/sqlite_minimum.sh /path/to/library
export LIBRARY_PATH=/path/to/library
export LD_LIBRARY_PATH=/path/to/library      # macOS 上是 DYLD_LIBRARY_PATH
crystal eval 'require "sqlite3"; puts String.new(LibSQLite3.libversion)'
crystal spec spec/sqlite
```

低于 3.37.0 时，`STRICT` 表的测试会跳过。

## 在 GitHub Actions 里

拉取请求会用锁定的依赖和 MySQL 8.4 跑完以上全部测试。每周一还会在 `main` 上用最新版 Crystal 和最新的兼容驱动自动再跑一遍，及早发现新版本带来的问题。想测 MySQL 9.3、另一种锁超时设置，或者最新的兼容驱动，手动运行 Checks 工作流。

## 性能测试

```sh
make benchmark           # 生成器
make benchmark-runtime   # 生成的代码
```

只比较同一台机器、同样编译器和驱动下的结果。`PRINT_DIGEST=1 make benchmark` 还会输出生成内容的摘要，用来确认优化没有改变输出。设置了 `DATABASE_URL` 或 `MYSQL_DATABASE_URL` 时，第二条命令还会测量真实的数据库往返。

## 代码结构

sqlc 解析 SQL，把表结构和查询的描述发给 crsql，crsql 返回一个 Crystal 文件。

| `src/crsql/` 下的文件 | |
| --- | --- |
| `cli.cr`、`project.cr`、`project_config.cr` | 命令、调用 sqlc，以及 `check` 比较用的临时副本 |
| `generator.cr` | 组装整个文件 |
| `type_mapper.cr`、`type_overrides.cr` | 数据库类型到 Crystal 类型 |
| `query_bindings.cr` | 参数 |
| `model_emitter.cr`、`query_method_emitter.cr` | 结构体和方法 |
| `runtime_*.cr`、`*_runtime.cr` | 写进输出的支撑代码，查询用到多少就写多少 |

有两条规则最重要。标准输出属于插件协议，提示信息要写到标准错误。新增类型映射时，要用真实驱动测试读和写，并覆盖 `NULL`。

## 本站

```sh
cd website
npm ci
npm run docs:dev
```

每一页都有英文版和 `zh/` 下的中文版，两边要一起改。
