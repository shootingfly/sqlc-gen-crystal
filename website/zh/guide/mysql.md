---
description: 在 MySQL 上使用 crsql：字符集、登录、类型、大 id、死锁和连接设置。
---

# MySQL

查询写法和其他数据库一样，只有三点不同：没有 `RETURNING`，[同名参数会变成两个](/zh/guide/parameters#mysql)，字符集要设置好。

## 新建项目 {#start-a-project}

```yaml [shard.yml]
dependencies:
  mysql:
    github: crystal-lang/crystal-mysql
    version: ~> 0.18.0
```

```sh
bin/crsql init --engine mysql --module Library::Store
bin/crsql generate
```

建库时，排序规则要和连接使用的一致，并以 `utf8mb4` 导入表结构：

```sh
mysql -e "CREATE DATABASE library CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
mysql --default-character-set=utf8mb4 library < db/schema.sql
export DATABASE_URL="mysql://app:password@localhost/library?encoding=utf8mb4_unicode_ci"
```

[快速开始](/zh/guide/quick-start#_4-call-it)里的程序可以直接用，把打开地址换成 `ENV["DATABASE_URL"]` 即可。

::: warning 报错 Illegal mix of collations（排序规则冲突）
MySQL 8 建库默认用 `utf8mb4_0900_ai_ci`，而驱动的 `encoding` 不支持它。这时，拿列和参数拼出来的文本比较就会报这个错，比如 `LIKE CONCAT('%', CAST(? AS CHAR), '%')`。像上面那样给数据库指定 `utf8mb4_unicode_ci`，或者在比较时加上 `COLLATE utf8mb4_unicode_ci`。
:::

## 登录与加密 {#sign-in-and-encryption}

跨网络连接时要加密，并核实对方身份：

```text
mysql://app:password@db.example.com/library?encoding=utf8mb4_unicode_ci&ssl-mode=verify_identity&ssl-ca=/path/to/ca.pem
```

`verify_ca` 检查证书，`verify_identity` 还会检查主机名。

MySQL 默认的登录方式 `caching_sha2_password`，要求账号第一次连接时走加密连接或 Unix 套接字，否则会报 `full authentication requires an encrypted or Unix-socket connection`。

## 类型 {#types}

| MySQL | Crystal |
| --- | --- |
| `TINYINT`、`SMALLINT`、`INT`、`BIGINT` | `Int8`、`Int16`、`Int32`、`Int64` |
| 以上加 `UNSIGNED` | `UInt8`、`UInt16`、`UInt32`、`UInt64` |
| `BOOLEAN` | `Int8`，因为 MySQL 实际存的是 `TINYINT` |
| `FLOAT`、`DOUBLE` | `Float32`、`Float64` |
| `DECIMAL` | `BigDecimal`，精确值 |
| `CHAR`、`VARCHAR`、`TEXT`、`ENUM`、`SET` | `String` |
| `BINARY`、`VARBINARY`、`BLOB` | `Bytes` |
| `DATE`、`DATETIME`、`TIMESTAMP` | `Time`，精确到微秒 |
| `TIME` | `Time::Span` |
| `JSON` | `JSON::Any` |
| `BIT`、`YEAR` | `UInt64`、`Int32` |

表达式常常需要类型转换：`CAST(SUM(id) AS SIGNED) AS total`。

连接的时区固定为 `+00:00`。如果代码改了会话时区，涉及日期的查询会报错，直到改回来。

### 把日期读成文本

`0000-00-00` 没有对应的 `Time`。如果数据里有这种日期，或者想原样保留日期字段，就读成文本：

```yaml [sqlc.yaml]
options:
  overrides:
    - db_type: date
      crystal_type: String
      db_read_type: String
```

需要的话，`datetime` 和 `timestamp` 也照此配置。

### 空间类型

把每个空间列映射为 `MySql::GeometryValue`，它会保留原始数据和坐标系编号，用 `wkb` 和 `srid` 读取：

```yaml [sqlc.yaml]
options:
  overrides:
    - column: places.shape
      crystal_type: MySql::GeometryValue
      db_read_type: Bytes
      converter: MySql::GeometryValue
```

sqlc 1.31.1 解析不了表结构里的空间列。给它一份把这些列写成 `BLOB` 的副本，真正建库仍用原来的那份。[示例](https://github.com/shootingfly/sqlc-gen-crystal/tree/main/examples/mysql/spatial)里两份都有。

## 超过 `Int64` 的 id {#ids-beyond-int64}

`:execlastid` 返回 `Int64`。如果 `BIGINT UNSIGNED` 主键可能超出这个范围，把查询名写进配置，它就会返回 `UInt64`：

```yaml [sqlc.yaml]
options:
  mysql_unsigned_insert_ids: [CreateAuthor]
```

## 死锁与锁等待超时

- **死锁**（`1213`）会回滚整个事务，要从头[重新执行](/zh/guide/errors#retry-a-deadlock)。
- **锁等待超时**（`1205`）只回滚当前语句。但如果服务器开启了 `innodb_rollback_on_timeout`，就会回滚整个事务。先确认这项设置，再决定重试什么。

连接断开后，生成的方法不会自己重新执行查询。

## 连接设置

写在连接地址里，和驱动自己的设置放在一起：

| 设置 | 默认值 | |
| --- | --- | --- |
| `crsql_statement_cache_size` | `128` | 每个连接缓存多少条预处理语句，`0` 表示不缓存 |
| `crsql_max_packet_size` | 64 MiB | 单条消息的上限，单位字节。服务器的 `max_allowed_packet` 同样有效 |
| `crsql_control_timeout` | `5` | [取消查询](/zh/guide/timeouts#cancel-from-another-fiber)时每个步骤最多等多少秒 |
