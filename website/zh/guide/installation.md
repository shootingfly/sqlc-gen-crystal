---
description: 安装 crsql 和 sqlc，并添加 PostgreSQL、MySQL 或 SQLite 的驱动。
---

# 安装

生成代码需要两个命令：`crsql` 和 `sqlc`。运行代码只需要一个依赖：你所用数据库的驱动。

## 需要准备什么 {#what-you-need}

- [Crystal](https://crystal-lang.org/install/) 1.22.0 或更新版本，低于 2.0。
- [sqlc](https://docs.sqlc.dev/en/v1.31.1/overview/install.html) **1.31.1**，crsql 就是用这个版本测试的。装好后确保它在 `PATH` 里。

```sh
crystal --version
sqlc version       # v1.31.1
```

## 加到项目里 {#add-it-to-your-project}

仓库名是 `sqlc-gen-crystal`，依赖名和命令名都是 `crsql`：

::: code-group

```yaml [PostgreSQL]
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```yaml [MySQL]
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: ~> 0.18.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

```yaml [SQLite]
dependencies:
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: ~> 0.24.0

development_dependencies:
  crsql:
    github: shootingfly/sqlc-gen-crystal
    version: ~> 1.1
```

:::

安装依赖，然后编译出命令：

```sh
shards install
mkdir -p bin
crystal build lib/crsql/src/cli.cr --release -o bin/crsql
bin/crsql --version
```

这样版本会锁在 `shard.lock` 里，团队里每个人生成的代码都一样。crsql 是开发依赖，你的应用运行时不会加载它。

::: tip 在用 Runcobo？
[Runcobo](https://runcobo.github.io/runcobo/) 会自动装好 crsql。直接运行 `bin/cobo generate`，用法见它的[数据库文档](https://runcobo.github.io/runcobo/guide/database)。
:::

## 装成全局命令

也可以从发布版本编译，再放进 `PATH`：

```sh
git clone --branch v1.1.0 https://github.com/shootingfly/sqlc-gen-crystal.git
cd sqlc-gen-crystal
mkdir -p bin
crystal build src/cli.cr --release -o bin/crsql
export PATH="$PWD/bin:$PATH"
```

文件名要保持 `crsql`，命令靠这个名字识别 `sqlc.yaml` 里属于自己的配置。

## 原生库

SQLite 驱动要链接 `libsqlite3` 3.35.0 或更新版本。MySQL 的 `DECIMAL` 用到 Crystal 的 `big`，它依赖 GMP（GNU 多精度算术库）。如果链接时提示找不到，就安装对应的开发包，在 Debian 和 Ubuntu 上是 `libsqlite3-dev` 和 `libgmp-dev`。

接下来，[运行第一条查询](/zh/guide/quick-start)。
