# 常用类型与数组

这些类型通过现有 `crystal-pg` 0.31.0 传输。新增编解码位于生成文件中，无需修改、替换或 fork 驱动，也不注册全局类型解码器；应用运行时仍不依赖 sqlc 或 Go。

## 没有日期的时刻

| PostgreSQL 类型 | 生成类型 | 含义 |
| --- | --- | --- |
| `time` / `time without time zone` | `TimeOfDay` | 一天内的时刻，保存从午夜起的微秒数 |
| `timetz` / `time with time zone` | `TimeWithZone` | 时刻与固定时区偏移，偏移单位为秒，向东为正 |
| 可空的上述类型 | `TimeOfDay?` / `TimeWithZone?` | 数据库空值映射为 `nil` |

这些类型按需生成在配置的模块中：

```crystal
clock = App::Store::TimeOfDay.new(13, 20, 30, 123456)
clock.microseconds
clock.to_db # => "13:20:30.123456"

end_of_day = App::Store::TimeOfDay.new(24)
end_of_day.to_db # => "24:00:00"

zoned = App::Store::TimeWithZone.new(clock, 8 * 3600)
zoned.time
zoned.offset_seconds # => 28800
zoned.to_db          # => "13:20:30.123456+08:00:00"
```

`TimeOfDay.new` 参数依次为小时、分钟、秒、微秒，后三项默认零。也可以使用 `from_microseconds(Int64)`。范围包含 `00:00:00` 与 `24:00:00`，精度为微秒；`24:00:00` 后不能再有小数。`TimeWithZone` 保存秒级偏移，绝对值必须小于十六小时。

两种类型都提供 `from_db(Bytes)`、实例 `to_db` 和类型方法 `to_db(value)`，正常查询会自动调用。它们保存时刻原值，不添加虚构日期，也不隐式转换为当前时区。已有 `date`、`timestamp`、`timestamptz` 仍映射为 Crystal `Time`。

语义依据 [PostgreSQL 日期与时间类型](https://www.postgresql.org/docs/16/datatype-datetime.html)。数据库对时间精度的声明和舍入仍由服务器处理；构造器拒绝越界值，不静默截断。

## 新增数组元素

支持以下元素的一至六维数组：

| PostgreSQL 元素 | 一维生成类型 |
| --- | --- |
| `json` / `jsonb` | `Array(JSON::Any?)` |
| `bytea` | `Array(Bytes?)` |
| `interval` | `Array(PG::Interval?)` |
| `time` | `Array(TimeOfDay?)` |
| `timetz` | `Array(TimeWithZone?)` |

数组本身可空时再追加 `?`；二维数组多套一层 `Array`。叶元素可空，中间子数组不接受 `nil`。读取核对实际维数和下界，空数组还原为相应类型的空数组。

文档数组会逐元素序列化为驱动可绑定的文本，读取后还原为 `JSON::Any`。数据库空元素与内容为 `null` 的文档不同：

```crystal
documents = [nil, JSON.parse("null"), JSON.parse(%({"name":"Ada"}))]
# 第一项是数据库空值，第二项是存在的文档，其内容为 null。
```

二进制数组保留任意字节，空二进制值与空元素不同。时间间隔保留月份、天数和微秒，不先折算成固定秒数。普通查询、逐行读取、嵌套结果和批量导入使用一致的编解码规则。

多维字面量的每一层需要一致的 Crystal 元素类型，例如：

```crystal
matrix = [[1, nil], [2, 3] of Int32?]
```

## 其他常用标量

`xml` 使用 `String`，`oid` 使用 `UInt32`；补充 `smallserial`、`serial2` 的小整数别名。它们沿用驱动已经提供的标量读取能力。对象编号数组等未映射元素仍在生成阶段报错。

## 与类型覆盖配合

文档、二进制和时间间隔数组的默认转换器输入为上表中的数组类型；多维数组对应嵌套类型。原始 `time`、`timetz` 标量在现有驱动中以 `Bytes` 读取，内置生成代码负责转换为时间类型。为这些标量配置自定义类型覆盖时，默认 `db_read_type` 为 `Bytes`，自定义转换器负责解码。

提供自定义 `to_db` 后，转换器需返回驱动能够直接绑定的值；例如文档数组应返回序列化后的字符串数组，不能假设驱动能直接编码 `Array(JSON::Any?)`。覆盖和重命名规则见 [类型覆盖](types.md) 与 [字段重命名](naming.md)。完整读写示例见 [查询文件](../examples/postgresql/query.sql) 和 [数据库测试](../spec/integration/common_types_spec.cr)。
