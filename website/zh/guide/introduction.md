---
description: crsql 做什么、怎么工作、有哪些取舍，以及适不适合你的项目。
---

# 为什么用 crsql？

crsql 把 SQL 文件变成 Crystal 方法。你照常写 SQL，编译器则清楚每条查询要什么参数、返回什么结果。

```sql [db/queries.sql]
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

```crystal
author = store.get_author?(id: 1)   # GetAuthorRow 或 nil
```

## 它解决什么问题

只用数据库驱动时，类型要自己列：

```crystal
db.query_one?("SELECT id, name, bio FROM authors WHERE id = $1", 1,
  as: {Int64, String, String?})
```

没有人检查这份清单。哪天 `name` 改了名，或者变成可空，程序照样能编译，直到查询执行时才出错。

crsql 会读你的表结构，类型它本来就知道。改了表结构后重新生成，所有对不上的地方都会变成编译错误。

## 它怎么工作

<Flow>
<FlowStep title="你写 SQL" code="schema.sql, queries.sql" note="表结构，以及带名字的查询" />
<FlowStep title="sqlc 检查" note="分析出每一列、每个参数的类型" />
<FlowStep title="crsql 生成 Crystal" code="queries.cr" note="每条查询一个结构体和一个方法" />
<FlowStep title="你提交代码" note="应用像编译普通文件一样编译它" />
</Flow>

[sqlc](https://sqlc.dev) 是 SQL 的编译器，crsql 是它的 Crystal 插件。两者只在开发机或 CI（持续集成）里运行，不会进生产环境。部署出去的应用里只有生成的代码和数据库驱动。

## 你要接受的取舍

- **每条查询都要自己写。** 再简单的读取也是文件里的几行 SQL。好处是，仓库里的 SQL 就是实际执行的 SQL。
- **查询的形状是固定的。** [可选条件](/zh/guide/recipes#optional-filters)没问题，但换一个排序列、多一个联表，就是另一条查询。
- **行与行之间没有关联。** 没有关联声明，也没有懒加载，[相关数据](/zh/guide/recipes#load-related-rows)要自己查。
- **多了一个步骤。** 改完 SQL 要运行 `crsql generate`。忘了也不怕，[`crsql check`](/zh/reference/cli#crsql-check) 会在 CI 里拦住。
- **sqlc 得看得懂你的查询。** 偶尔要加个[类型转换](/zh/guide/results#when-the-type-is-wrong)，它才能得出正确的类型。

如果你喜欢 SQL，又希望尽早发现错误，crsql 很合适。如果你要在运行时拼查询（比如报表工具），或者想要带回调和关联的模型对象，它就不合适。crsql 也不执行数据库迁移，迁移工具随你选。

## 从这里开始

<div class="card-grid">
<a class="card link" href="./quick-start">

**快速开始** →

新建一个 SQLite 项目，不用装数据库服务。

</a>
<a class="card link" href="./existing-app">

**已有项目** →

保留现有的表结构或迁移文件，把 crsql 加进来。

</a>
<a class="card link" href="../compare/sqlc-go">

**用过 Go 版 sqlc** →

哪些一样，哪些不同。

</a>
</div>
