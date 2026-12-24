---
description: 把 crsql 加进已有数据库、表结构或迁移文件的应用。
---

# 接入已有项目

crsql 只需要读到你的表结构，并知道查询放在哪。它不会改你的表，你也可以一条一条地迁移查询。

## 1. 安装

在 `shard.yml` 里[加上 crsql 和驱动](/zh/guide/installation#add-it-to-your-project)，并编译出命令。

## 2. 指向你的表结构 {#_2-point-it-at-your-schema}

在项目根目录创建 `sqlc.yaml`：

```yaml [sqlc.yaml]
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql
      format: json
sql:
  - engine: postgresql        # 或 mysql、sqlite
    schema: db/migrations     # 文件或目录
    queries: db/queries       # 文件或目录
    codegen:
      - plugin: crystal
        out: src/db           # 生成 src/db/queries.cr
        options:
          module: MyApp::Store
```

`schema` 可以是迁移文件目录。sqlc 认识[好几种迁移工具](https://docs.sqlc.dev/en/v1.31.1/howto/ddl.html)的格式，包括 dbmate、goose 和 golang-migrate，并会跳过其中的回滚部分。用别的工具时，让它指向导出的表结构文件。

已经在用 sqlc，比如给 Go 服务生成代码？在现有配置里加上插件和 `codegen` 条目即可。之后 `crsql generate` 会运行所有生成器，`crsql check` 只检查 Crystal 的输出。

::: tip
`crsql init` 可以替你写这个文件。已有的 `db/schema.sql` 和 `db/queries.sql` 会保留。
:::

## 3. 先迁移一条查询

给它起个名字：

```sql [db/queries/authors.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```sh
bin/crsql generate
```

## 4. 复用现有的连接池

```crystal
require "./db/queries"

store = MyApp::Store::Queries.new(db)          # db 是你的 DB::Database
store.get_author?(id: 1)
```

应用的其他部分可以继续直接用 `db`。如果已经开了事务，就把事务传进去，让两边走同一个连接：

```crystal
db.transaction do |tx|
  tx.connection.exec "..."                     # 还没迁移的代码
  store.with_transaction(tx).get_author?(id: 1)
end
```

::: warning MySQL 和 SQLite
生成的文件还会调整驱动，而且对整个进程生效，例如支持 MySQL 现在的登录方式、清理 SQLite 的语句。加进来之后，直接调用驱动的代码也要测一遍。
:::

## 5. 在 CI 里检查

```sh
bin/crsql check
```

完整的配置见[部署](/zh/guide/deployment#in-ci)。
