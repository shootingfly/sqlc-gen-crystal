# 嵌套查询结果

`sqlc.embed` 将表的完整字段投影成一个嵌套记录，可与普通结果列混用：

```sql
-- name: ListAuthorBooks :many
SELECT sqlc.embed(a), sqlc.embed(b), 99::integer AS marker
FROM authors a
LEFT JOIN books b ON b.author_id = a.id
ORDER BY a.id, b.id;
```

生成接口相当于：

```crystal
struct ListAuthorBooksRow
  getter authors : AuthorsRow?
  getter books : BooksRow?
  getter marker : Int32
end
```

访问时先判断关联记录是否存在：

```crystal
queries.list_author_books.each do |row|
  if book = row.books
    puts book.title
  end
end
```

数据库每行对应一个结果记录。一位作者有多本图书时会返回多行，不会自动把图书聚合成数组。单行查询仍生成严格方法和带 `?` 的可空方法，两者都保留多行检查。

## 类型与命名

- 嵌套记录始终使用稳定的表类型，如 `AuthorsRow`、`BooksRow`，不需要启用 `emit_table_models`。
- 启用 `emit_table_models` 后，可兼容的完整表查询也复用这些类型。关闭时，普通查询仍使用查询专属类型。
- 非默认模式加模式名前缀，例如 `audit.users` 生成 `AuditUsersRow`。类型名称冲突会在生成阶段报错。
- 结果字段使用 sqlc 提供的物理表名。自连接的两个 `authors` 生成 `authors`、`authors_2`；与普通列重名时也按投影顺序添加数字后缀。
- 表内字段保留原表的可空性、枚举及数组映射。类型覆盖按物理模式、表和列匹配，表别名不会改变覆盖规则。

## 外连接与空值

已用真实数据库验证内连接、左外连接、右外连接、全外连接和自连接。

sqlc 1.31.1 的插件消息未区分这些连接的嵌套记录可空性，因此当前全部保守生成 `TableRow?`，内连接也需要检查记录是否为 `nil`。记录存在时，表内原本非空的字段仍为非空类型。

生成器要求嵌套表至少有一列声明为非空。读取时先消费整组可空的原始字段，以其中一列非空字段判断关联是否缺失；整组为空时返回 `nil`。布尔值 `false`、数值零、空字符串和文档中的 `null` 都不会被误判为记录缺失。

只有确认记录存在后才调用枚举解码和自定义转换器；外连接缺失记录不会调用非空转换器。表字段全部可空时，无法可靠区分“没有关联记录”和“存在一条字段全为空的记录”，生成阶段会明确报错。可改用显式字段投影，自行选择存在标识。

## 当前边界

- 仅在查询结果位置支持 `sqlc.embed`，不支持把嵌套记录作为参数。
- 依赖 sqlc 提供的目录和完整物理表字段，不支持任意表达式分组为嵌套记录。
- 使用 `FROM authors a` 等表别名传入 `sqlc.embed(a)`。不要对宏直接写 `sqlc.embed(a) AS author`：sqlc 1.31.1 会错误改写展开后的列引用，不能用这种方式修改结果字段名。
- 不会自动加载关联、管理对象状态或合并多行。

完整查询和测试见 [普通查询示例](../examples/postgresql/query.sql)、[类型覆盖示例](../examples/postgresql/typed_queries.sql) 和 [数据库测试](../spec/integration/embedding_spec.cr)。上游宏语义见 [sqlc 官方文档](https://docs.sqlc.dev/en/latest/reference/macros.html#sqlc-embed)。
