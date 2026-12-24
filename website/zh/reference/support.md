---
description: PostgreSQL、MySQL 和 SQLite 各支持什么、有哪些限制，以及 crsql 测试过的版本。
---

# 功能支持

本页对应 crsql 1.1.0。✅ 可用且有测试 · ⚠️ 可用但有限制 · 🔎 能生成代码，但还没有数据库测试 · — 不支持。

## 查询

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| `:one`、`:many`、`:exec`、`:execrows`、`:execresult` | ✅ | ✅ | ✅ |
| `:execlastid` | — 用 `RETURNING` | ✅ | ⚠️ 建议用 `RETURNING` |
| `RETURNING` | ✅ | — | ✅ |
| 插入或更新 | ✅ | ✅ | ✅ |
| `sqlc.slice` 列表 | ✅ | ✅ | ✅ |
| 数组作为一个参数 | ✅ | — | — |
| 联表和聚合 | ⚠️ 注意可空性 | ⚠️ 部分要转换类型 | ⚠️ 部分要转换类型 |
| `sqlc.embed` | ⚠️ 始终可空 | 🔎 | 🔎 |
| 批量操作 | ⚠️ 逐条执行 | 🔎 | 🔎 |
| `:copyfrom` | ⚠️ 仅普通插入 | — | — |

## 执行

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| 事务和保存点 | ✅ | ✅ | ✅ |
| 事务模式 | — | — | ✅ |
| 时限 | ✅ | ⚠️ 仅读取 | ⚠️ 不含等待锁的时间 |
| 取消 | — | ⚠️ 需要另一个连接 | ⚠️ 要从另一个线程取消 |
| 观察器 | ✅ | ✅ | ✅ |
| `unique_violation?`、`lock_timeout?` | ✅ | ✅ | ✅ |
| `deadlock?` | ✅ | ✅ | — SQLite 没有死锁错误 |

## 类型

| | PostgreSQL | MySQL | SQLite |
| --- | --- | --- | --- |
| 数字、文本、二进制、布尔 | ✅ | ✅ | ✅ |
| 精确小数 | ✅ `PG::Numeric` | ✅ `BigDecimal` | ⚠️ 要指定转换 |
| 日期和时间 | ✅ | ⚠️ 固定 UTC | ⚠️ `DATE` 是文本 |
| JSON | ✅ `JSON::Any` | ✅ `JSON::Any` | ⚠️ 按文本处理 |
| 枚举 | ✅ Crystal 枚举 | ⚠️ `String` | — |
| 数组 | ⚠️ 最多六维 | — | — |
| 空间类型 | ⚠️ 需要转换器 | ⚠️ 需要类型覆盖 | — |

## 暂不支持

- 在 PostgreSQL 上取消查询
- PostgreSQL 和 MySQL 的隔离级别选项
- 服务器端游标，以及一次往返发送整批查询
- 整个请求共用一个截止时间
- PostgreSQL 网络地址、范围和向量的内置映射

数据库迁移、关联和自动重试是有意留给应用自己处理的。

## 测试过的版本 {#tested-versions}

| | |
| --- | --- |
| Crystal | 1.22.3 |
| sqlc | 1.31.1 |
| PostgreSQL | 16，配 `crystal-pg` 0.31.0 |
| MySQL | 8.4 和 9.3，配 `crystal-mysql` 0.18.0 |
| SQLite | 3.35.0 及更新版本，配 `crystal-sqlite3` 0.24.0 |

想自己跑测试，见[参与开发](/zh/contributing)。细节见 [1.0.0 的验证记录](https://github.com/shootingfly/sqlc-gen-crystal/blob/v1.0.0/docs/zh-CN/release-verification.md)。
