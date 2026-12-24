---
description: 让多条查询一起提交或一起撤销，嵌套事务，以及接入已经打开的事务。
---

# 事务

代码块里的操作要么全部保存，要么全部不保存：

```crystal
store.transaction do |tx|
  author = tx.create_author(name: "Ada", email: nil, bio: nil)
  tx.create_book(author_id: author.id, title: "Notes")
end
```

查询要在 `tx` 上调用。在 `store` 上调用会用另一个连接，既不属于这个事务，也看不到它的改动。

## 撤销

任何异常都会触发回滚，然后继续向外抛：

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
  raise "出错了"   # 什么都没有保存
end
```

想安静地回滚，就抛 `DB::Rollback`，这时代码块返回 `nil`：

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
  raise DB::Rollback.new
end
```

## 返回值

代码块返回什么，事务就返回什么。因为有 `DB::Rollback`，类型是可空的：

```crystal
author = store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
end.not_nil!
```

只要你从不抛 `DB::Rollback`，用 `.not_nil!` 就是安全的。

## 只撤销一部分

事务里再开事务，就是一个保存点。内层失败后，外层可以继续：

```crystal
store.transaction do |tx|
  tx.create_author(name: "Grace", email: nil, bio: nil)
  begin
    tx.transaction do |nested|
      nested.create_author(name: "Ada", email: "ada@example.com", bio: nil)
    end
  rescue error
    raise error unless Library::Store.unique_violation?(error)
  end
  tx.create_author(name: "Joan", email: nil, bio: nil)
end
```

即使 Ada 的邮箱已被占用，Grace 和 Joan 也会保存。在 PostgreSQL 上必须用保存点，因为一旦出错，它会拒绝这个事务里后续的所有操作。

## 接入已经打开的事务

```crystal
db.transaction do |transaction|
  tx = store.with_transaction(transaction)
  tx.create_author(name: "Ada", email: nil, bio: nil)
end
```

要传事务本身，不要传它的连接，这样嵌套的代码块才能成为保存点。

## 隔离级别

SQLite 可以传 [`mode:`](/zh/guide/sqlite#transactions)。PostgreSQL 和 MySQL 暂时没有对应的选项。在 PostgreSQL 上，可以自己打开事务，用第一条语句来设置：

```crystal
db.transaction do |transaction|
  transaction.connection.exec "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE"
  tx = store.with_transaction(transaction)
  tx.count_books
end
```

## 事务要短

事务会占着连接，往往还占着锁。不要在里面调用其他服务或发邮件：万一回滚，邮件已经发出去了。放到代码块之后再做，或者在同一个事务里存一条任务，由后台进程去发。
