---
description: 在 CI 里检查生成的代码，安全地修改表结构，升级 crsql，以及回滚。
---

# 部署

服务器上什么都不用装。生成的代码是程序的一部分，`sqlc` 和 `crsql` 只留在开发机和 CI（持续集成）里。

## 在 CI 里 {#in-ci}

如果有人改了 SQL 却忘了生成，这个任务就会失败：

```yaml [.github/workflows/ci.yml]
name: CI
on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: crystal-lang/install-crystal@v1
        with:
          crystal: 1.22.3
      - uses: sqlc-dev/setup-sqlc@v4
        with:
          sqlc-version: 1.31.1
      - run: shards install --frozen
      - run: |
          mkdir -p bin
          crystal build lib/crsql/src/cli.cr -o bin/crsql
          bin/crsql check
      - run: crystal spec
```

`crsql check` 不连接数据库，但你的测试应该连。用和生产环境相同的数据库、相同的版本来跑测试。

## 首次上线前

- 提交 `shard.lock` 和生成的代码。
- 设置 `max_pool_size`，并[算清楚](/zh/guide/connections#connection-urls)所有进程的连接总数。
- 确定[时限](/zh/guide/timeouts)，想好[哪些要重试](/zh/guide/errors#retry-a-deadlock)。
- 打开[查询日志](/zh/guide/observing)。
- 测一测麻烦的情况：`NULL`、空结果、重复数据、连接断开。

## 修改表结构

部署过程中，新旧两个版本会同时运行，共用一份表结构，所以两边都要能用：

| 改动 | 顺序 |
| --- | --- |
| 新增表或可空列 | 先迁移，再部署 |
| 删除列 | 先部署不再使用它的代码，再迁移 |
| 重命名列 | 加新列，两列都写，切换读取，最后删旧列 |

查询里要写明列名。用 `SELECT *` 时，生成的代码只认生成时的那些列。

## 升级 crsql

crsql 会把一部分支撑代码写进 `queries.cr`，所以只换命令没有效果，还要重新生成：

```sh
shards update crsql
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
bin/crsql generate
git diff src/db
```

看一遍差异，跑一遍测试，然后一起提交。crsql 遵循语义化版本，不兼容的改动只会出现在新的主版本里，见[更新日志](/zh/changelog)。

升级驱动也一样。在 MySQL 和 SQLite 上，生成的代码会调整驱动，所以先对照 [crsql 测试过的版本](/zh/reference/support#tested-versions)测一遍。

## 回滚

生成的代码随提交一起走，退回上一个版本，查询也就跟着回去了。只要确认表结构仍然适用。
