---
description: 从空目录开始，用 SQLite 一步步跑通第一条有类型的查询。
---

# 快速开始

你会做一个小小的图书目录：新增作者、列出作者，再加一条自己的查询。它用 SQLite，不需要数据库服务。先准备好 Crystal、[sqlc 1.31.1](/zh/guide/installation#what-you-need) 和 `sqlite3` 命令。

## 1. 创建项目

```sh
crystal init app library
cd library
```

在 `shard.yml` 末尾加上驱动和 crsql：

```yaml [shard.yml]
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: ~> 0.24.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

安装依赖，编译出命令：

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

## 2. 初始化 crsql

```sh
bin/crsql init --engine sqlite --module Library::Store
```

它会写三个文件：

```tree
sqlc.yaml           # SQL 在哪，代码生成到哪
db/
  schema.sql        # 示例表 authors
  queries.sql       # 四条示例查询
```

看看 `db/queries.sql`。每条查询都有一个名字，和一个说明返回什么的标记：

```sql [db/queries.sql]
-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;
```

## 3. 生成代码

```sh
bin/crsql generate
sqlite3 library.db < db/schema.sql
```

第一条命令生成 `src/db/queries.cr`。第二条用同一份表结构建库，因为 crsql 只读表结构文件，从不碰数据库。

## 4. 调用 {#_4-call-it}

```crystal [src/demo.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  store.create_author(name: "Ada", bio: nil)

  store.list_authors.each do |author|
    puts "#{author.id}: #{author.name}"
  end
end
```

```sh
crystal run src/demo.cr
# 1: Ada
```

`ListAuthors` 变成了 `list_authors`。每一行是一个结构体；因为这一列是 `NOT NULL`，所以 `author.name` 是 `String`。每运行一次，就会多一个 Ada。

## 5. 加一条查询

在 `db/queries.sql` 末尾加上：

```sql [db/queries.sql]
-- name: SearchAuthors :many
SELECT id, name FROM authors WHERE name LIKE sqlc.arg(pattern) ORDER BY name;
```

```sh
bin/crsql generate
```

现在多了一个方法，参数名来自 `sqlc.arg(pattern)`：

```crystal [src/search.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  store.search_authors(pattern: "A%").each do |author|
    puts author.name
  end
end
```

```sh
crystal run src/search.cr
# Ada
```

这些行有 `id` 和 `name`，没有 `bio`，因为你没有查它。写 `author.bio` 试试，程序会编译不过。

## 6. 故意写错

把 `GetAuthor` 里的 `name` 改成 `nme`，再生成一次：

```text
db/queries.sql:7:12: column "nme" does not exist
```

错误没有机会变成代码。把它改回来。

再试试忘记“这一行可能不存在”：

```crystal [src/broken.cr]
require "./db/queries"

Library::Store.open("sqlite3:./library.db") do |store|
  author = store.get_author?(id: 1)
  puts author.name
end
```

```text
 5 | puts author.name
                 ^---
Error: undefined method 'name' for Nil (compile-time type is (Library::Store::GetAuthorRow | Nil))
```

没有这个作者时，`get_author?` 返回 `nil`，Crystal 要求你说清楚这时该怎么办：

```crystal
if author = store.get_author?(id: 1)
  puts author.name
end
```

## 7. 提交

把 `src/db/queries.cr` 和 SQL 一起提交，不要手动改它。在 CI（持续集成）里运行下面这条命令，两者对不上就会失败：

```sh
bin/crsql check
# Queries and generated files are up to date.
```

## 接下来

- **了解各种标记。** [编写查询](/zh/guide/queries)讲解 `:one`、`:many` 等。
- **照抄常见写法。** [查询示例](/zh/guide/recipes)里有筛选、分页、插入或更新、联表。
- **换数据库。** 配置 [PostgreSQL](/zh/guide/postgresql) 或 [MySQL](/zh/guide/mysql)。
- **随手查。** [速查表](/zh/guide/cheatsheet)把所有内容放在一页。
