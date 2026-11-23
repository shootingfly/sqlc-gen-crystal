require "spec"
require "../../examples/postgresql/generated/queries"
require "../../examples/postgresql/generated/naming/queries"

private def with_common_store(&)
  url = ENV["DATABASE_URL"]
  url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
  DB.open(url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors, common_values, typed_records RESTART IDENTITY")
      yield Example::Store::Queries.new(tx), Example::NamedStore::Queries.new(tx), tx.connection
      tx.rollback
    end
  end
end

private def common_values(id = 1_i64)
  {
    id:               id,
    clock:            Example::Store::TimeOfDay.new(23, 59, 59, 999999),
    zoned_clock:      Example::Store::TimeWithZone.new(Example::Store::TimeOfDay.new(24), -57599),
    clocks:           [[Example::Store::TimeOfDay.new(0), nil], [Example::Store::TimeOfDay.new(24), Example::Store::TimeOfDay.new(1, 2, 3, 4)] of Example::Store::TimeOfDay?],
    zoned_clocks:     [Example::Store::TimeWithZone.new(Example::Store::TimeOfDay.new(12, 30), 19815), nil, Example::Store::TimeWithZone.new(Example::Store::TimeOfDay.new(0), -1800)],
    documents:        [JSON.parse("null"), nil, JSON.parse(%({"quote":"\\"\\\\\\t\\n世界"})), JSON.parse("\"NULL\"")],
    binary_documents: [[JSON.parse("null"), nil], [JSON.parse("\"\""), JSON.parse("[1,2]")] of JSON::Any?],
    binaries:         [Bytes[0, 255, 92, 9, 10], nil, Bytes.empty],
    durations:        [[PG::Interval.new(-123456_i64, -2, -3), nil], [PG::Interval.new(0_i64, 0, 0), PG::Interval.new(123456789_i64, 40, 12)] of PG::Interval?],
  }
end

describe "common PostgreSQL types" do
  it "round trips clock times and document, byte and interval arrays with exact null semantics" do
    with_common_store do |queries, _, _|
      values = common_values
      row = queries.save_common_value(**values)
      row.clock.should eq(values[:clock])
      row.clock.to_db.should eq("23:59:59.999999")
      row.zoned_clock.should eq(values[:zoned_clock])
      row.zoned_clock.not_nil!.to_db.should eq("24:00:00-15:59:59")
      row.clocks.should eq(values[:clocks])
      row.zoned_clocks.should eq(values[:zoned_clocks])
      row.documents.should eq(values[:documents])
      row.binary_documents.should eq(values[:binary_documents])
      row.binaries.should eq(values[:binaries])
      row.durations.should eq(values[:durations])
      queries.get_common_value?(id: values[:id]).should eq(row)
      streamed = [] of Example::Store::CommonValuesRow
      queries.list_common_values { |item| streamed << item }
      streamed.should eq([row])
    end
  end

  it "preserves empty arrays, nullable arrays and nullable scalar clock times" do
    with_common_store do |queries, _, _|
      values = common_values.merge(zoned_clock: nil, clocks: nil, zoned_clocks: nil, documents: nil, binary_documents: nil, binaries: nil, durations: nil)
      nil_row = queries.save_common_value(**values)
      nil_row.zoned_clock.should be_nil
      nil_row.clocks.should be_nil
      nil_row.zoned_clocks.should be_nil
      nil_row.documents.should be_nil
      nil_row.binary_documents.should be_nil
      nil_row.binaries.should be_nil
      nil_row.durations.should be_nil
      empty = values.merge(clocks: [] of Array(Example::Store::TimeOfDay?), zoned_clocks: [] of Example::Store::TimeWithZone?,
        documents: [] of JSON::Any?, binary_documents: [] of Array(JSON::Any?), binaries: [] of Bytes?, durations: [] of Array(PG::Interval?))
      row = queries.save_common_value(**empty)
      row.clocks.not_nil!.should be_empty
      row.zoned_clocks.not_nil!.should be_empty
      row.documents.not_nil!.should be_empty
      row.binary_documents.not_nil!.should be_empty
      row.binaries.not_nil!.should be_empty
      row.durations.not_nil!.should be_empty
    end
  end

  it "uses the same codecs in COPY and embedded records without changing the driver" do
    with_common_store do |queries, _, _|
      values = common_values
      queries.copy_common_values([Example::Store::CopyCommonValuesParams.new(**values)]).should eq(1_i64)
      imported = queries.get_common_value(id: 1_i64)
      imported.documents.should eq(values[:documents])
      imported.binary_documents.should eq(values[:binary_documents])
      imported.binaries.should eq(values[:binaries])
      imported.durations.should eq(values[:durations])
      imported.clock.should eq(values[:clock])
      imported.zoned_clock.should eq(values[:zoned_clock])
      imported.clocks.should eq(values[:clocks])
      imported.zoned_clocks.should eq(values[:zoned_clocks])
      queries.create_author(name: "Present", bio: nil)
      queries.create_author(name: "Missing", bio: nil)
      nested = queries.list_nested_common_values
      nested[0].common_values.should eq(imported)
      nested[1].common_values.should be_nil
      duplicate = Example::Store::CopyCommonValuesParams.new(**values.merge(id: 2_i64))
      expect_raises(PQ::PQError) { queries.copy_common_values([duplicate, Example::Store::CopyCommonValuesParams.new(**values)]) }
      queries.get_common_value?(id: 2_i64).should be_nil
    end
  end

  it "validates temporal constructors and binary input without silently truncating values" do
    Example::Store::TimeOfDay.from_microseconds(86_400_000_000_i64).to_db.should eq("24:00:00")
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.new(24, 0, 0, 1) }
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.new(-1) }
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.new(1, 60) }
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.new(1, 0, 0, 1_000_000) }
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.from_microseconds(-1_i64) }
    expect_raises(ArgumentError) { Example::Store::TimeOfDay.from_db(Bytes.empty) }
    expect_raises(ArgumentError) { Example::Store::TimeWithZone.from_db(Bytes.new(8)) }
    expect_raises(ArgumentError) { Example::Store::TimeWithZone.new(Example::Store::TimeOfDay.new(0), 57600) }
    expect_raises(ArgumentError) { Example::Store::TimeWithZone.new(Example::Store::TimeOfDay.new(0), -57600) }
  end

  it "reads time values created by PostgreSQL with both offset directions and second precision" do
    with_common_store do |queries, _, connection|
      connection.exec("INSERT INTO common_values(id,clock,zoned_clock) VALUES(1,'24:00:00','00:00:00.000001+15:59:59'),(2,'00:00:00.000001','23:59:59.999999-00:00:01')")
      first = queries.get_common_value(id: 1_i64)
      first.clock.microseconds.should eq(86_400_000_000_i64)
      first.zoned_clock.not_nil!.offset_seconds.should eq(57599)
      first.zoned_clock.not_nil!.time.microseconds.should eq(1_i64)
      second = queries.get_common_value(id: 2_i64)
      second.clock.microseconds.should eq(1_i64)
      second.zoned_clock.not_nil!.offset_seconds.should eq(-1)
      second.zoned_clock.not_nil!.time.microseconds.should eq(86_399_999_999_i64)
      extra = queries.extra_scalar_types(document: "<note>世界</note>", object_id_: 4294967295_u32)
      extra.document.should eq("<note>世界</note>")
      extra.object_id_.should eq(4294967295_u32)
    end
  end
end

describe "renaming with physical-column type overrides" do
  it "shares renamed table records and applies wildcard and exact overrides through aliases and nesting" do
    with_common_store do |_, named, _|
      writer = named.create_named_author(display_name: "Ada", bio: nil)
      writer.should be_a(Example::NamedStore::Writer)
      writer.id.should be_a(Example::RecordId)
      writer.display_name.should eq("Ada")
      named.get_named_author(author_id: writer.id).should eq(writer)
      book = named.create_named_book(author_id: writer.id, title: "Book")
      book.should be_a(Example::NamedStore::Book)
      book.id.should be_a(Example::Identifier)
      book.author_id.should eq(writer.id)
      row = named.list_named_author_books.first
      row.writer.should eq(writer)
      row.books.should eq(book)
      result = named.named_authors_by_list(ids: [writer.id]).first
      result.should be_a(Example::NamedStore::WriterSummary)
      result.key.should eq(writer.id)
      result.caption.should eq("Ada")
    end
  end

  it "uses renamed parameter records for batches and renamed fields during COPY" do
    with_common_store do |_, named, _|
      items = [Example::NamedStore::WriterInput.new(display_name: "Batch", bio: "Bio")]
      writers = named.batch_named_authors(items)
      writers[0].display_name.should eq("Batch")
      named.copy_named_authors([Example::NamedStore::CopyNamedAuthorsParams.new(display_name: "Copy", bio: nil)]).should eq(1_i64)
      named.list_named_author_books.map(&.writer.not_nil!.display_name).should eq(["Batch", "Copy"])
    end
  end

  it "renames enum types without changing their database labels" do
    with_common_store do |_, named, connection|
      id = connection.query_one("INSERT INTO typed_records(external_id,status,audit_status,raw_status,amount) VALUES(1,'draft','enabled','draft',1) RETURNING id", as: Int64)
      status = named.lookup_named_status(id: Example::Identifier.new(id)).status
      status.should eq(Example::NamedStore::PublicationStatus::Draft)
      status.to_db.should eq("draft")
    end
  end
end
