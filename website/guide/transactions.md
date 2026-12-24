---
description: Commit several queries together or not at all, nest transactions, and join one you already opened.
---

# Transactions

Everything in the block is saved together, or not at all:

```crystal
store.transaction do |tx|
  author = tx.create_author(name: "Ada", email: nil, bio: nil)
  tx.create_book(author_id: author.id, title: "Notes")
end
```

Call the queries on `tx`. A call on `store` uses another connection, so it isn't part of the transaction and can't see its changes.

## Undo

Any exception rolls back and carries on up:

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
  raise "Something went wrong"   # nothing was saved
end
```

To roll back quietly, raise `DB::Rollback`. The block then returns `nil`:

```crystal
store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
  raise DB::Rollback.new
end
```

## Return a value

The transaction returns what the block does. Its type is nilable, because of `DB::Rollback`:

```crystal
author = store.transaction do |tx|
  tx.create_author(name: "Ada", email: nil, bio: nil)
end.not_nil!
```

If you never raise `DB::Rollback`, `.not_nil!` is safe.

## Recover from part of it

A transaction inside another is a savepoint. If it fails, the outer one can go on:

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

Grace and Joan are saved even if Ada's address is taken. PostgreSQL needs the savepoint here: after an error, it refuses everything else in the transaction.

## Join one you already have

```crystal
db.transaction do |transaction|
  tx = store.with_transaction(transaction)
  tx.create_author(name: "Ada", email: nil, bio: nil)
end
```

Pass the transaction itself, not its connection, so that nested blocks become savepoints.

## Isolation levels

SQLite takes a [`mode:`](/guide/sqlite#transactions). For PostgreSQL and MySQL there's no option yet. On PostgreSQL, set it with the first statement of a transaction you open yourself:

```crystal
db.transaction do |transaction|
  transaction.connection.exec "SET TRANSACTION ISOLATION LEVEL SERIALIZABLE"
  tx = store.with_transaction(transaction)
  tx.count_books
end
```

## Keep it short

A transaction holds a connection, and often locks. Don't call other services or send mail inside one: if it rolls back, the mail is already gone. Do that after the block, or save a job in the same transaction and let a worker send it.
