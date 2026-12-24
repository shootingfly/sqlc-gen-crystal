---
description: crsql 命令：init、generate 和 check 的选项与退出码。
---

# 命令

一共三个，加 `--help` 可以查看各自的选项。

## `crsql init`

```sh
crsql init --engine sqlite --module Library::Store
```

写入 `sqlc.yaml`、`db/schema.sql` 和 `db/queries.sql`，里面有示例表和查询。

| 选项 | 默认值 | |
| --- | --- | --- |
| `--engine` | `postgresql` | `postgresql`、`mysql` 或 `sqlite` |
| `--module` | `App::Store` | 生成代码所在的模块 |

不会覆盖已有的 SQL 文件。如果已经有 sqlc 配置，会直接停下。

## `crsql generate`

```sh
crsql generate
```

用你的配置运行 sqlc，为每个条目写出 `queries.cr` 并格式化。表结构、查询或配置有改动后都要运行。

| 选项 | 默认值 | |
| --- | --- | --- |
| `-f`、`--file` | 当前目录下的 `sqlc.yaml`、`sqlc.yml` 或 `sqlc.json` | 使用哪个配置文件 |

## `crsql check` {#crsql-check}

```sh
crsql check
```

生成到临时目录，再和现有文件比较。它不改动项目，也不需要数据库，同样支持 `--file`。

```text
Queries and generated files are up to date.
```

## 退出码

`0` 表示成功，其他都是失败：SQL 有错、缺少工具，或者 `check` 发现代码过期。提示信息输出到标准错误。

## 需要安装什么

`generate` 和 `check` 会在 `PATH` 里找 `sqlc` 和 `crystal`。`crsql` 自己不必在 `PATH` 里，它会告诉 sqlc 去哪里找。但如果你直接运行 `sqlc generate`，就需要在。

## `crsql --version`

输出版本号，如 `1.1.0`。
