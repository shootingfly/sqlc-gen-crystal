---
layout: home
title: crsql — 写 SQL，调用有类型的 Crystal 方法
titleTemplate: false

hero:
  name: crsql
  text: 写 SQL，调用有类型的方法
  tagline: 给查询起个名字，运行一条命令，就能像普通 Crystal 方法一样调用。参数和结果都按你的表结构检查，支持 PostgreSQL、MySQL 和 SQLite。
  image:
    src: /logo.svg
    alt: crsql
  actions:
    - theme: brand
      text: 快速开始
      link: /zh/guide/quick-start
    - theme: alt
      text: 为什么用 crsql？
      link: /zh/guide/introduction
    - theme: alt
      text: GitHub
      link: https://github.com/shootingfly/sqlc-gen-crystal
---

<div class="home-section home-first">

## 从查询到方法

<p class="home-lead">表和查询由你写，方法由 <code>crsql generate</code> 生成，类型直接来自数据库列。</p>

<div class="home-split">
<div class="home-tree">

```tree
db/
  schema.sql        # 你写
  queries.sql       # 你写
sqlc.yaml
src/
  db/
    queries.cr      # crsql 生成
  app.cr            # 你写
```

</div>
<div class="home-code">

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal [src/app.cr]
require "./db/queries"

Library::Store.open(ENV["DATABASE_URL"]) do |store|
  if author = store.get_author?(id: 1)   # 一行，或 nil
    puts author.name                     # String
    puts author.bio || "暂无简介"      # String | Nil
  end
end
```

</div>
</div>
</div>

<div class="home-section">

## 写错了，构建就停下

<p class="home-lead">列名拼错，生成时报错；忘了处理 <code>nil</code>，编译时报错。都不用等用户来发现。</p>

::: code-group

```text [列不存在]
$ bin/crsql generate
db/queries.sql:7:12: column "nme" does not exist
```

```text [行可能不存在]
 5 | puts author.name
                 ^---
Error: undefined method 'name' for Nil (compile-time type is (Library::Store::GetAuthorRow | Nil))
```

```text [参数类型不对]
 3 | store.get_author?(id: "1")
           ^----------
Error: no overload matches 'Library::Store::Queries#get_author?', id: String
```

```text [代码已过期]
$ bin/crsql check
crsql: Generated file is missing or out of date: /home/ada/library/src/db/queries.cr
crsql: Run crsql generate and commit the generated files.
```

:::

</div>

<div class="home-section">

## 功能一览

<div class="card-grid home-features">
<a class="card" href="./guide/queries">
<img src="/icons/shield.svg" alt="" width="24" height="24">

**有类型的查询**

返回一行、多行、行数，还是什么都不返回，在 SQL 旁边写明就行。

</a>
<a class="card" href="./reference/support">
<img src="/icons/database.svg" alt="" width="24" height="24">

**三种数据库**

PostgreSQL、MySQL 和 SQLite，各用各的类型和 SQL 语法。

</a>
<a class="card" href="./guide/transactions">
<img src="/icons/layers.svg" alt="" width="24" height="24">

**事务**

一个代码块，要么全部提交，要么全部回滚。嵌套时使用保存点。

</a>
<a class="card" href="./guide/batches">
<img src="/icons/queue.svg" alt="" width="24" height="24">

**批量导入**

用 <code>COPY</code> 把大量数据流式写入 PostgreSQL。

</a>
<a class="card" href="./guide/errors">
<img src="/icons/route.svg" alt="" width="24" height="24">

**错误分类**

直接判断是重复数据、死锁，还是锁等待超时。

</a>
<a class="card" href="./guide/timeouts">
<img src="/icons/server.svg" alt="" width="24" height="24">

**超时与取消**

给单次调用设时限，或者从另一个纤程取消它。

</a>
<a class="card" href="./guide/observing">
<img src="/icons/terminal.svg" alt="" width="24" height="24">

**查询日志**

每次调用都报告查询名、耗时和错误。

</a>
<a class="card" href="./reference/types">
<img src="/icons/book.svg" alt="" width="24" height="24">

**自定义类型**

把数据库列直接读成你应用里的类型。

</a>
</div>

</div>

<div class="home-section home-start">

## 现在就试试

装好 Crystal、[sqlc](/zh/guide/installation#what-you-need) 和 SQLite，几分钟就能跑通第一条查询。

[运行第一条查询 →](/zh/guide/quick-start){.home-cta}

</div>
