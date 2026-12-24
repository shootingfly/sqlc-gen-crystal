---
description: 在 PostgreSQL 上使用 crsql，以及类型、数组、枚举和 JSON 如何对应到 Crystal。
---

# PostgreSQL

PostgreSQL 的支持最完整，包括枚举、数组和 `COPY`。本手册的大部分示例都用它。

## 新建项目

```yaml [shard.yml]
dependencies:
  pg:
    github: will/crystal-pg
    version: ~> 0.31.0
```

```sh
bin/crsql init --engine postgresql --module Library::Store
bin/crsql generate

createdb library
psql library -v ON_ERROR_STOP=1 -f db/schema.sql
export DATABASE_URL=postgres://localhost/library
```

[快速开始](/zh/guide/quick-start#_4-call-it)里的程序可以直接用，把打开地址换成 `ENV["DATABASE_URL"]` 即可。

## 类型 {#types}

| PostgreSQL | Crystal |
| --- | --- |
| `smallint`、`integer`、`bigint` | `Int16`、`Int32`、`Int64` |
| `real`、`double precision` | `Float32`、`Float64` |
| `numeric` | `PG::Numeric`，精确值 |
| `boolean` | `Bool` |
| `text`、`varchar`、`char(n)`、`xml` | `String` |
| `bytea` | `Bytes` |
| `date`、`timestamp`、`timestamptz` | `Time` |
| `time`、`timetz` | `TimeOfDay`、`TimeWithZone`，在你的模块里 |
| `interval` | `PG::Interval` |
| `uuid` | `UUID` |
| `json`、`jsonb` | `JSON::Any` |
| 枚举 | 你模块里的 Crystal 枚举 |
| 数组 | `Array(T?)`，最多六维 |

其他类型，比如 `inet`、范围或向量，可以在查询里转成 `text`，或者[自己配置映射](/zh/reference/types)。

## 枚举

```sql
CREATE TYPE book_status AS ENUM ('draft', 'published', 'out-of-print');
```

```crystal
Library::Store::BookStatus::OutOfPrint.to_db                # "out-of-print"
Library::Store::BookStatus.from_db("out-of-print")
```

新增枚举值后要重新生成。读到代码不认识的值会抛异常，所以要先部署新代码，再写入新值。

## 数组

数组元素是可空的，因为 PostgreSQL 不保证里面没有空值。读取时去掉 `nil`：

```crystal
book = store.get_book(id: 1)
book.tags.compact              # Array(String)
```

传参时可以直接用 `Array(String)`。数组的下界必须是 1，这也是默认值。

## JSON

```sql
-- name: SetMetadata :execrows
UPDATE books SET metadata = sqlc.narg(metadata) WHERE id = sqlc.arg(id);
```

```crystal
store.set_metadata(id: 1, metadata: JSON.parse(%({"pages": 40})))
store.set_metadata(id: 1, metadata: nil)                 # NULL
store.set_metadata(id: 1, metadata: JSON::Any.new(nil))  # JSON 里的 null
```

## 不带日期的时间

`time` 和 `timetz` 有专门的类型，不会凭空补上日期：

```crystal
clock = Library::Store::TimeOfDay.new(13, 20, 30)
clock.to_db                                              # "13:20:30"
Library::Store::TimeWithZone.new(clock, 8 * 3600).to_db  # "13:20:30+08:00:00"
```

偏移量以秒为单位，UTC（协调世界时）以东为正。只有查询用到时才会生成这两个类型。

## 精确数值

驱动读出来的是 `PG::Numeric`，`to_s` 会保留每一位。写入时不必手动构造，传文本再转换就行：

```sql
-- name: SetPrice :execrows
UPDATE books SET price = sqlc.arg(price)::text::numeric WHERE id = sqlc.arg(id);
```

```crystal
store.set_price(id: 1, price: "19.90")
```

如果经常用 `numeric`，可以统一映射成 `BigDecimal`，代码见[自定义类型](/zh/reference/types#read-a-column-as-your-own-type)。
