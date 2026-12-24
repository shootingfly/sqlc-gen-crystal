---
description: 关于 crsql 的简短回答：命名、ORM、迁移、动态 SQL 和生成的代码。
---

# 常见问题

## 选择 crsql

### 它是 ORM（对象关系映射）吗？

不是通常意义上的 ORM。你能得到有类型的行和方法，但 SQL 要自己写。没有模型、回调和关联。

### 仓库为什么叫 sqlc-gen-crystal？

sqlc 的插件都这样命名，方便 sqlc 用户找到。依赖名和命令名都是 `crsql`。

### 一定要用 Runcobo 吗？

不用，任何 Crystal 程序都可以用 crsql。[Runcobo](https://runcobo.github.io/runcobo/) 是使用它的 Web 框架，会替你配置好。

### 会比直接用驱动慢吗？

它用的就是驱动：绑定参数、执行 SQL、读取列，和手写差不多。支撑代码会多做一些检查和清理，如果在意性能，请用自己的查询测一下。

## 写 SQL

### 能在运行时拼查询吗？

不能，查询在生成时就固定了。大多数搜索用[可选条件](/zh/guide/recipes#optional-filters)就够了。其余情况可以在同一个连接池上直接用驱动：`db.query(...)`。

### 能按用户选择的列排序吗？

每种排序写一条查询，或者用 `CASE`：

```sql
-- name: ListBooksSorted :many
SELECT id, title FROM books
ORDER BY
  CASE WHEN sqlc.arg(sort)::text = 'title' THEN title END,
  id DESC;
```

### 查询能拆成多个文件吗？

可以，让 `queries:` 指向一个目录，最后都在同一个模块里。

### 它会执行迁移吗？

不会，迁移工具随你选。如果 sqlc [认识它的文件格式](https://docs.sqlc.dev/en/v1.31.1/howto/ddl.html)，让 `schema:` 指向迁移目录即可。

## 生成的代码

### 要提交吗？

要。这样构建应用时不需要 sqlc，审查代码的人也能看到变化。

### 能手动改吗？

不能，下次 `crsql generate` 会覆盖。想加方法，就在自己的文件里重新打开这个类：

```crystal [src/store.cr]
require "./db/queries"

class Library::Store::Queries
  def author_name(id : Int64) : String
    get_author?(id: id).try(&.name) || "未知"
  end
end
```

### 为什么这么长？

里面带了事务、超时和错误处理的支撑代码，所以应用运行时不需要 crsql。

### 生成时会连接数据库吗？

默认不会，它只读 SQL 文件。如果你[配置了数据库](https://docs.sqlc.dev/en/v1.31.1/reference/config.html)，sqlc 可以用它来辅助分析。
