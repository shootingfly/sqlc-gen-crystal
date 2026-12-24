# crsql

[![Checks](https://github.com/shootingfly/sqlc-gen-crystal/actions/workflows/ci.yml/badge.svg)](https://github.com/shootingfly/sqlc-gen-crystal/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/shootingfly/sqlc-gen-crystal)](https://github.com/shootingfly/sqlc-gen-crystal/releases)
[![Docs](https://img.shields.io/badge/docs-online-blue)](https://shootingfly.github.io/sqlc-gen-crystal/zh/)
[![Crystal](https://img.shields.io/badge/crystal-%3E%3D%201.22-black?logo=crystal)](https://crystal-lang.org)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[English](README.md)

crsql 把带名字的 SQL 查询变成经过类型检查的 Crystal 方法，支持 PostgreSQL、MySQL 和 SQLite。SQL 由你来写，每条查询要什么参数、返回什么结果，编译器都清楚。

**[快速开始](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/quick-start)** · [为什么用 crsql？](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/introduction) · [速查表](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/cheatsheet) · [完整文档](https://shootingfly.github.io/sqlc-gen-crystal/zh/)

## 从查询到方法

```sql
-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

运行 `crsql generate`，然后调用：

```crystal
require "./db/queries"

Library::Store.open(ENV["DATABASE_URL"]) do |store|
  if author = store.get_author?(id: 1)   # 一行，或 nil
    puts author.name                     # String
    puts author.bio || "暂无简介"      # String | Nil
  end
end
```

列名拼错，生成时报错；忘了处理 `nil`，编译时报错。crsql 在开发机或 CI（持续集成）里调用 [sqlc](https://sqlc.dev) 分析 SQL，部署出去的应用里只有生成的代码和数据库驱动。

## 安装

需要 Crystal 1.22 或更新版本，以及 [sqlc 1.31.1](https://docs.sqlc.dev/en/v1.31.1/overview/install.html)。依赖名和命令名都是 `crsql`：

```yaml
development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
```

还要加上所用数据库的驱动，见[安装](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/installation)。已经有数据库的项目，见[接入已有项目](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/existing-app)。

## 更多

- 数据库：[PostgreSQL](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/postgresql)、[MySQL](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/mysql)、[SQLite](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/sqlite)、[功能支持](https://shootingfly.github.io/sqlc-gen-crystal/zh/reference/support)
- [查询示例](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/recipes)
- [配置](https://shootingfly.github.io/sqlc-gen-crystal/zh/reference/configuration)
- [部署](https://shootingfly.github.io/sqlc-gen-crystal/zh/guide/deployment)
- [更新日志](https://shootingfly.github.io/sqlc-gen-crystal/zh/changelog)
- [参与开发](https://shootingfly.github.io/sqlc-gen-crystal/zh/contributing)

基于 [MIT 许可证](LICENSE)发布。
