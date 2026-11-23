require "spec"
require "../../examples/postgresql/generated/queries"
require "../../examples/postgresql/generated/typed/queries"

private def with_embedded_store(&)
  DB.open(ENV["DATABASE_URL"]) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors, typed_records, presence_samples RESTART IDENTITY")
      yield Example::Store::Queries.new(tx), tx.connection
      tx.rollback
    end
  end
end

describe "nested query results" do
  it "reads inner and left joins, preserving following scalar fields and multiple rows" do
    with_embedded_store do |queries, _|
      queries.list_nested_author_books.should be_empty
      first = queries.create_author(name: "First", bio: nil)
      second = queries.create_author(name: "Second", bio: "Biography")
      book = queries.create_book(author_id: first.id, title: "First book")
      queries.create_book(author_id: first.id, title: "Second book")
      rows = queries.list_nested_author_books
      rows.size.should eq(3)
      rows[0].authors.should eq(first)
      rows[0].books.should eq(book)
      rows[1].books.not_nil!.title.should eq("Second book")
      rows[2].authors.should eq(second)
      rows[2].books.should be_nil
      rows.map(&.marker).should eq([99, 99, 99])
      rows.map(&.before_marker).should eq([41, 41, 41])
      result = queries.get_nested_author_book(id: book.id)
      result.authors.should eq(first)
      result.books.should eq(book)
      queries.get_nested_author_book?(id: book.id).should eq(result)
      queries.get_nested_author_book?(id: 999_i64).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_nested_author_book(id: 999_i64) }
    end
  end

  it "distinguishes both sides of a self join using deterministic duplicate-field names" do
    with_embedded_store do |queries, _|
      first = queries.create_author(name: "First", bio: nil)
      second = queries.create_author(name: "Second", bio: nil)
      rows = queries.list_nested_self_join
      rows[0].authors.should eq(first)
      rows[0].authors_2.should eq(second)
      rows[1].authors.should eq(second)
      rows[1].authors_2.should be_nil
    end
  end

  it "handles missing records on either side of right and full joins" do
    with_embedded_store do |queries, _|
      author = queries.create_author(name: "Author", bio: nil)
      book = queries.create_book(author_id: author.id, title: "Book")
      right = queries.list_nested_right_join.first
      right.authors.should be_nil
      right.books.should eq(book)
      full = queries.list_nested_full_join
      full.size.should eq(2)
      full[0].authors.should eq(author)
      full[0].books.should be_nil
      full[1].authors.should be_nil
      full[1].books.should eq(book)
    end
  end

  it "uses nullness rather than truthiness to detect the presence of a record" do
    with_embedded_store do |queries, connection|
      queries.create_author(name: "Author", bio: nil)
      queries.list_nested_presence.first.presence_samples.should be_nil
      connection.exec("INSERT INTO presence_samples (active, note) VALUES (false, NULL)")
      row = queries.list_nested_presence.first
      row.presence_samples.not_nil!.active.should be_false
      row.presence_samples.not_nil!.note.should be_nil
      row.marker.should eq(17)
    end
  end

  it "decodes embedded enums, arrays and custom conversions only for present records" do
    with_embedded_store do |queries, connection|
      first = queries.create_author(name: "Present", bio: nil)
      second = queries.create_author(name: "Missing", bio: nil)
      connection.exec(<<-SQL, first.id)
        INSERT INTO typed_records (external_id, parent_id, status, optional_status, statuses, audit_status, raw_status,
                                   amount, optional_amount, payload, numbers, email)
        VALUES ($1, 7, 'in-progress', NULL, ARRAY['draft', NULL, '中文']::author_status[], 'enabled', 'draft',
                12345678901234567890.123456789, NULL, 'null'::jsonb, ARRAY[1, NULL, 3], 'ada@example.com')
        SQL
      typed = Example::TypedStore::Queries.new(connection)
      rows = typed.list_nested_typed_records
      present = rows[0]
      present.authors.not_nil!.id.should eq(Example::Identifier.new(first.id))
      record = present.typed_records.not_nil!
      record.should be_a(Example::TypedStore::TypedRecordsRow)
      record.id.should be_a(Example::RecordId)
      record.external_id.should eq(Example::ExternalId.new(first.id))
      record.parent_id.should eq(Example::Identifier.new(7_i64))
      record.status.to_db.should eq("in-progress")
      record.optional_status.should be_nil
      record.statuses.not_nil!.map(&.try(&.to_db)).should eq(["draft", nil, "中文"])
      record.audit_status.to_db.should eq("enabled")
      record.raw_status.should eq("draft")
      record.amount.text.should eq("12345678901234567890.123456789")
      record.optional_amount.should be_nil
      record.payload.not_nil!.value.should eq(JSON.parse("null"))
      record.numbers.not_nil!.values.should eq([1, nil, 3])
      record.email.not_nil!.value.should eq("ada@example.com")
      present.total.value.should eq(1)
      rows[1].authors.not_nil!.id.value.should eq(second.id)
      rows[1].typed_records.should be_nil
      rows[1].total.value.should eq(1)
    end
  end
end
