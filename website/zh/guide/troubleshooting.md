---
description: crsql 的报错是什么意思，怎么解决。
---

# 常见问题排查

按报错信息查找。前一组出现在生成代码时，后一组出现在程序运行时。

## 生成代码时

### `sqlc was not found`

没有安装 [sqlc](/zh/guide/installation#what-you-need)，或者它不在 `PATH` 里。用 `sqlc version` 确认。

### `column "nme" does not exist`

前面的数字依次是查询的文件、行和列。如果这一列确实存在，说明 `schema:` 指向的文件过期了。sqlc 读的是那个文件，不是你的数据库。

### `Unsupported MySQL database type "any"`

sqlc 推断不出某个参数或列的类型。PostgreSQL 和 SQLite 的报错也类似。[加上类型转换](/zh/guide/parameters#tell-sqlc-the-type)。如果是 crsql 没有映射的类型，就[自己指定](/zh/reference/types)。

### `Use :one or :many for statements with result columns`

语句会返回行（比如用了 `RETURNING`），标记却是 `:exec` 一类。改标记，或者去掉 `RETURNING`。

### `specifies parameter ":many" without containing a RETURNING clause`

正好相反：语句不返回行，却用了 `:one` 或 `:many`。改用 `:exec` 或 `:execrows`，或者加上 `RETURNING`。

### `duplicate query name`

同一组里有两条查询重名，可能在不同的文件里。改掉一个。

### `Query method "..." is duplicated or reserved`

这个名字对应的方法 store 已经有了，比如 `Transaction`。给查询换个名字。

### `No crsql codegen entry found`

在 `sqlc.yaml` 里，插件的 `cmd` 必须是名为 `crsql` 的程序，并且要有 `codegen` 条目引用这个插件的 `name`。

### `Generated file is missing or out of date`

这是 `crsql check` 在正常工作。运行 `crsql generate` 并提交。如果反复出现，说明有人用的 crsql 或 sqlc 版本不一样。

## 程序运行时

### 查询没错，读取结果却抛异常

值是 `NULL`，类型却说不会为空。几乎都是因为对空表做聚合，或者 `LEFT JOIN` 没有匹配上。用 [`nullable_results`](/zh/guide/results#when-the-type-is-wrong) 声明。

### `sqlc.slice parameter ids must not be empty`

SQL 不允许 `IN ()`。调用前先[判断列表是否为空](/zh/guide/parameters#lists)。

### SQLite 报 `no such table`

程序打开了另一个文件，多半是目录不对，SQLite 就新建了一个空库。改用绝对路径。

### MySQL 报 `Illegal mix of collations`，或者文字变成 `?`

数据库、表结构导入和连接三处的字符集不一致，[要一起设置](/zh/guide/mysql#start-a-project)。已经存成 `?` 的文字找不回来，只能重新导入。

### `full authentication requires an encrypted or Unix-socket connection`

MySQL 不会明文发送密码，请[打开加密](/zh/guide/mysql#sign-in-and-encryption)。

### 请求在等连接

连接都被占用了。检查这几处：在事务里调用其他服务、`:many` 的代码块太慢、在事务里误用了 `store`（会再占一个连接）。

## 还是没解决？

[提一个 issue](https://github.com/shootingfly/sqlc-gen-crystal/issues)，附上查询、相关的表，以及 `crsql --version` 和 `sqlc version` 的输出。
