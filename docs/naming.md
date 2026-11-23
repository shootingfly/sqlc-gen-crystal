# 字段与类型重命名

在本插件的 `codegen.options.rename` 中配置。字段目标使用小写蛇形名称，类型目标使用大写开头的简单常量：

```yaml
options:
  module: App::Store
  emit_table_models: true
  rename:
    name: display_name
    lookup: author_id
    authors: writer
    authors_row: Writer
    books_row: Book
    list_author_names_row: AuthorSummary
    batch_create_authors_params: WriterInput
    author_status: PublicationStatus
```

## 字段和参数

小写目标按 sqlc 提供的字段或参数名称匹配：

- `name: display_name` 同时影响结果中的 `name` 字段和名为 `name` 的查询参数。
- `lookup: author_id` 将 `sqlc.arg(lookup)` 生成的关键字参数改为 `author_id`，查询文本和绑定位置保持原样。
- 查询使用结果别名时，匹配别名。例如 `SELECT name AS label` 需要配置 `label: caption`。
- `authors: writer` 将嵌套结果字段 `authors` 改为 `writer`，不会改动表名。
- 共享表记录和嵌套表记录的内部字段使用同一规则。

字段配置是全局的列名映射，不能用 `users.name` 定向修改某个表的字段；需要查询专属名称时使用结果别名。查询方法名仍由查询标记中的名称决定。

目标必须是合法的 Crystal 字段名称；保留字和对象方法会追加下划线，例如 `class` 生成 `class_`。重命名导致两个不同来源字段产生同名时，生成阶段报错。同一字段重复出现的自连接仍添加数字后缀，例如 `writer`、`writer_2`。未显式重命名时保留原有名称清理与去重规则。

## 记录与枚举类型

大写目标的键使用**默认生成类型名称的蛇形形式**，目标是最终类型名称，不自动追加 `Row` 或 `Params`：

| 默认类型 | 配置键 | 示例目标 |
| --- | --- | --- |
| `AuthorsRow` | `authors_row` | `Writer` |
| `AuditUsersRow` | `audit_users_row` | `AuditUser` |
| `ListAuthorNamesRow` | `list_author_names_row` | `AuthorSummary` |
| `BatchCreateAuthorsParams` | `batch_create_authors_params` | `WriterInput` |
| `AuthorStatus` | `author_status` | `PublicationStatus` |

这套键遵循 crsql 的默认类型名，不依赖英文单复数推断。记录类型、枚举名称、批量输入类型都可以改名；枚举成员和数据库原始标签保持原样。内置类型、`Queries` 和内部辅助类型不能作为重命名目标。不同记录、参数或枚举产生类型冲突时会明确报错。

`emit_table_models` 的复用条件仍然检查物理来源、顺序、类型和可空性。重命名本身不会合并不同查询的投影，也不会改变数据库类型覆盖的匹配对象。已经共享的完整表记录和 `sqlc.embed` 会统一使用改名后的表类型。

完整配置和可编译示例见 [sqlc.yaml](../sqlc.yaml) 与 [生成示例](../examples/postgresql/generated/naming/queries.cr)。上游配置概念见 [sqlc 字段重命名说明](https://docs.sqlc.dev/en/latest/howto/rename.html)；本插件采用适合 Crystal 的字段名称和默认类型键。
