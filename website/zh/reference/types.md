---
description: 用类型覆盖和转换器，把列读写成你自己的类型。
---

# 自定义类型

类型覆盖可以改变某一列，或者某种数据库类型对应的 Crystal 类型。如果驱动不能直接读出这个类型，就由转换器来处理。

## 把列读成自己的类型 {#read-a-column-as-your-own-type}

下面把所有 `numeric` 变成 `BigDecimal`。先写一个有两个方法的转换器：

```crystal [src/types.cr]
require "pg"
require "big"

module Library
  module PriceConverter
    def self.from_db(value : PG::Numeric) : BigDecimal
      BigDecimal.new(value.to_s)
    end

    def self.to_db(value : BigDecimal) : String
      value.to_s
    end
  end
end
```

`from_db` 收到驱动读出的值，`to_db` 返回驱动能发送的值。`NULL` 不用你处理，遇到它时两个方法都不会被调用。

然后在配置里引用：

```yaml [sqlc.yaml]
options:
  module: Library::Store
  requires:
    - ../types                                # 相对于 src/db/queries.cr
  overrides:
    - db_type: pg_catalog.numeric
      crystal_type: ::BigDecimal
      converter: ::Library::PriceConverter
```

重新生成后，价格在参数和结果里都是 `BigDecimal`：

```crystal
store.set_price(id: 1, price: BigDecimal.new("19.90"))
store.get_book(id: 1).price   # BigDecimal?
```

名字以 `::` 开头，避免在 store 模块内部查找。

## 选择覆盖哪些列

| 键 | |
| --- | --- |
| `column` | 某一列：`books.price`，或者带上模式名 `public.books.price`。`*` 表示任意，如 `'*.*.id'` |
| `db_type` | 某种类型的所有列，如 `pg_catalog.numeric` |
| `crystal_type` | 想要的类型，不带 `?` |
| `converter` | 提供 `from_db` 和 `to_db` 的模块。驱动能直接读出这个类型时不需要 |
| `db_read_type` | 驱动读出的类型。crsql 不认识的数据库类型必须写 |
| `nullable` | `true` 只匹配可空的，`false` 只匹配非空的。默认都匹配 |
| `array` | `true` 匹配这种类型的数组，并把数组作为整体处理 |

每条规则只能写 `column` 或 `db_type` 其中之一。列规则优先于类型规则，更具体的列规则优先于更宽泛的。两条规则同样具体时会报错。

规则匹配的是表结构里的名字，查询里的别名不影响。

## 不用转换器

只把某一列 PostgreSQL 枚举读成文本：

```yaml
overrides:
  - column: books.status
    crystal_type: String
```

能这样写，是因为驱动可以把枚举读成 `String`。只改 `crystal_type` 并不会转换值。

## crsql 不认识的类型

像 PostgreSQL 的 `inet`、范围类型、`vector`，最简单的办法是在查询里转换：

```sql
-- name: ListVisits :many
SELECT id, address::text AS address FROM visits;
```

转换器要用真实数据测试读和写两个方向，包括 `NULL` 和你预期的最大值。
