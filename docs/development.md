# 查询检查、参数记录与生成文档

## 检查查询和生成结果

```sh
crsql check
crsql check --file config/sqlc.yaml
```

`check` 检查配置中使用 crsql 的条目：先调用 sqlc 做语法和类型分析，再在临时目录生成代码、用 Crystal 格式化，并逐个比较已有的 `queries.cr`。内容一致时退出码为零，缺失或过期时退出码为一，并提示运行 `crsql generate`。sqlc 或格式化失败时保留相应退出码。

检查不会写入项目的生成目录，也不会格式化或修改已有文件。临时文件在正常返回或异常展开时清理。支持多个输出、结构和查询的列表或通配路径，以及 `sqlc.yaml`、`sqlc.yml`、`sqlc.json`；相对路径以原配置文件所在目录为基准。多个 crsql 条目指向同一个生成文件时明确报错，避免覆盖或比较歧义。

其他语言的生成条目会从临时配置中移除，不运行它们的插件。检查所需工具与 `generate` 相同：本机 sqlc、Crystal 和 crsql。应用运行时仍只需要生成代码及驱动。

例如在持续集成中运行：

```sh
shards install --frozen
crsql check
crystal spec
```

`check` 不是应用编译检查，不执行应用测试或数据库迁移；应用编译和真实数据库测试仍由项目自己的构建与测试流程负责。查询分析沿用 sqlc 配置；规则检查继续使用 `sqlc vet`，本命令不会自动运行 `vet` 或 `verify`。

## 普通查询的参数记录

在对应的 `codegen.options` 中开启：

```yaml
options:
  module: App::Store
  emit_params_struct: true
```

默认关闭。开启后，有参数的普通查询会生成 `<查询名>Params` 记录以及接受该记录的重载。例如：

```sql
-- name: CreateAuthor :one
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio;
```

```crystal
input = App::Store::CreateAuthorParams.new(name: "Ada", bio: nil)
author = queries.create_author(input)
optional_author = queries.create_author?(input)

# 关键字调用继续可用。
queries.create_author(name: "Ada", bio: nil)
```

字段顺序按参数位置排列；构造器支持位置参数和具名参数。所有字段都必须提供，可空字段显式传入 `nil`。字段和记录类型遵循 `rename`，字段类型与关键字参数一致，支持枚举、数组、动态列表和自定义类型覆盖。转换器仍在执行查询时调用，不在构造记录时调用。

支持 `:one` 的严格与可空方法、`:many` 的数组与块形式，以及 `:exec`、`:execrows`、`:execresult`。无参数查询不生成空参数记录。批量查询和导入原有的参数记录始终生成，不受此选项影响。

```crystal
input = App::Store::FindAuthorsByIdsParams.new([1_i64, 2_i64, nil])
authors = queries.find_authors_by_ids(input)
queries.find_authors_by_ids(input) do |author|
  puts author.name
end
```

参数记录重载委托给原关键字方法，因此共享单行数量检查、类型转换、事务连接和超时处理。逐行读取的提前退出、非局部返回与异常仍然释放结果。生成记录与已有结果、表记录或枚举重名时会在生成阶段报错。

## 查询说明与来源

sqlc 传入的查询说明会自动放到每个生成方法的文档注释中，包括参数记录重载、可空方法、逐行读取、批量和导入方法。提供了来源文件名时，也会生成 `Source` 注释。例如：

```sql
-- name: GetAuthor :one
-- 按编号获取作者。
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);
```

对应生成方法上会保留查询说明和 `# Source: "query.sql"`。来源使用 sqlc 提供的文件名；当前上游通常只提供文件基本名，没有查询行号。这里不会伪造完整路径或行号。

如需同时展示查询语句，可开启：

```yaml
options:
  emit_sql_as_comment: true
```

该选项默认关闭，开启后在方法上方添加语句代码块。展示的是 sqlc 传入的语句，命名参数和宏可能已经被改写为位置占位符，并非原文件的逐字副本。查询说明不依赖此选项；查询文本常量也继续生成。

这些是供开发者阅读的注释，不参与运行时查询执行。表、列和枚举类型注释也会按物理来源带入对应的生成类型及字段，规则见 [数据库注释透传](database-comments.md)。

## 驱动兼容性检查

数据库检查组合 MySQL 8.4、9.3 与两种依赖方式：严格使用锁文件，以及解析 `shard.yml` 允许范围内的最新驱动补丁。后者只在临时检查环境更新锁文件；两种方式都要求生成代码可以重复生成。

MySQL 和 SQLite 实库测试均在同一个可执行文件中加载两份独立生成的模块，覆盖共享调用方事务、各自的异常及取消令牌类型，以及不同 SQLite 模块之间的嵌套进度回调恢复。备用生成示例一同提交，由 `make generate` 重建。

两组 MySQL 8.4 检查还会使用 SQLite 3.35.0 运行完整 SQLite 测试。该版本是支持 `RETURNING` 的最低版本。`spec/support/sqlite_minimum.sh` 从官方源码构建独立测试库，并验证官方公布的源码摘要。测试先确认实际加载的原生库版本，系统库测试仍单独执行；旧版本库仅作为兼容性测试样本。

## 生成器性能基准

```sh
make benchmark
PRINT_DIGEST=1 make benchmark
```

基准以发布优化模式编译，分别扫描含 1,000、5,000、10,000 个字段的查询，以及生成含 100、500、1,000 张表和对应查询的模块。每项输出重复 5 次扫描或 3 次生成的累计耗时与累计分配字节数；不包含构建输入、解析输入或访问数据库的时间。分配总量不代表峰值内存占用。

设置 `PRINT_DIGEST=1` 会打印各次生成内容的摘要，方便比较优化前后的输出是否一致。比较耗时时使用默认模式，固定编译器和依赖，并在同一台机器重复运行；基准不设置容易受机器负载影响的测试门槛。

查询扫描直接按字节偏移匹配原字符串，先验证一次编码，再跳过各次匹配的重复编码检查，遵循 [Crystal 的匹配选项要求](https://crystal-lang.org/api/1.22.0/Regex/MatchOptions.html)。表目录按模式名和表名索引，结果类型名也在每次生成开始时索引，避免随查询数量反复遍历整个请求。索引只用于定位候选，表模型复用仍检查列顺序、来源、类型和空值属性。

类型覆盖基准另用 100 条各返回 20 个字段的查询，分别配置 0、5、25、100 条精确列规则或通配列规则，累计生成 3 次。该组使用默认的独立查询结果类型。覆盖规则在映射器初始化时完成规范化与歧义检查；精确列和数据库类型通过索引查找，通配规则按具体程度匹配，避免每次生成字段的类型、读取和绑定代码时重复拆分所有规则。列规则优先级、数组与空值筛选保持一致。

## 运行时性能基准

```sh
make benchmark-runtime
MYSQL_DATABASE_URL=mysql://root@127.0.0.1:3306/crsql_test make benchmark-runtime
```

这些基准直接加载已提交的生成代码，以发布优化模式测量运行时实现。修改运行时模板后，先执行 `make generate`。MySQL 组默认仅从内存中的物理数据包读取固定数量的 32、1,024、65,536 字节字符串，用于单独观察解码开销，无需数据库连接。

提供专用测试库地址时，还会在独占连接的临时表中写入 2,048 行，每行含两个 1,024 字节文本字段，分别用预处理和文本协议完整读取 10 次。建表、写入和预热在计时之外；读取计时包含真实数据库传输。临时表随连接关闭而释放。输出为累计耗时与累计分配量，不能当成峰值内存或所有业务查询的加速比例。

SQLite 组使用独立的内存数据库，分别读取整数、浮点数、文本，以及混合数值、空值和文本的结果。每组完整读取 3 次，每次 100,000 行、每行 4 个字段；预热在计时之外。标量读取逐值检查存储类型，直接读取整数、浮点数和空值，避免为了处理文本中的零字节而重复查询这些字段的类型。二进制字段继续使用驱动的复制逻辑，文本仍按实际字节长度读取。
