require "spec"
require "../../examples/postgresql/generated/queries"
require "../../examples/postgresql/generated/typed/queries"

private def with_advanced_store(&)
  url = ENV["DATABASE_URL"]
  url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
  DB.open(url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors, array_samples, typed_records RESTART IDENTITY")
      yield Example::Store::Queries.new(tx), tx, db
      tx.rollback
    end
  end
end

private class BrokenCopySource
  include Enumerable(Example::Store::CopyAuthorsParams)

  def initialize(@bio : String? = nil)
  end

  def each(&)
    yield Example::Store::CopyAuthorsParams.new("Discarded", @bio)
    yield Example::Store::CopyAuthorsParams.new("Also discarded", nil)
    raise ArgumentError.new("input failed")
  end
end

private def array_values(id = 1_i64)
  {
    id: id, matrix: [[1, nil], [2, 3] of Int32?], cube: [[["quote\"\\\t\n", nil]], [["世界", "NULL"] of String?]],
    statuses: [[Example::Store::AuthorStatus::Draft, nil], [Example::Store::AuthorStatus.from_db(""), Example::Store::AuthorStatus.from_db("中文")] of Example::Store::AuthorStatus?],
    uuids: [UUID.new("550e8400-e29b-41d4-a716-446655440000"), nil],
  }
end

describe "advanced generated queries" do
  it "expands repeated lists alongside scalars, quoted dollars and multiple list arguments" do
    with_advanced_store do |queries, _, _|
      first = queries.create_author(name: "Ada", bio: nil)
      second = queries.create_author(name: "quote' 世界", bio: nil)
      args = {excluded: "Nobody", ids: [first.id, second.id], names: ["anything", "x'); DELETE FROM authors; --"]}
      queries.find_authors_by_list(**args).map(&.id).should eq([first.id, second.id])
      streamed = [] of Int64
      queries.find_authors_by_list(**args) { |row| streamed << row.id }
      streamed.should eq([first.id, second.id])
      queries.find_authors_by_list(**args.merge(ids: [second.id])).map(&.id).should eq([second.id])
      expect_raises(ArgumentError, /must not be empty/) { queries.find_authors_by_list(**args.merge(ids: [] of Int64)) }
      expect_raises(ArgumentError, /65535/) { queries.find_authors_by_list(**args.merge(ids: Array.new(65535, first.id))) }
      queries.delete_authors_by_list(ids: [first.id], excluded: "Nobody").should eq(1_i64)
      queries.count_authors.total.should eq(1)
    end
  end

  it "streams without retaining all rows and releases results after break, return and errors" do
    with_advanced_store do |queries, _, _|
      queries.list_authors { |_| fail "empty result must not yield" }.should be_nil
      3.times { |index| queries.create_author(name: "Author #{index}", bio: nil) }
      names = [] of String
      queries.list_authors { |row| names << row.name }.should be_nil
      names.size.should eq(3)
      queries.list_authors { |_| break }
      expect_raises(ArgumentError, "callback failed") do
        queries.list_authors { |_| raise ArgumentError.new("callback failed") }
      end
      first_streamed_author(queries).name.should eq("Author 0")
      queries.count_authors.total.should eq(3)
      nested = [] of Example::Store::ListNestedAuthorBooksRow
      queries.list_nested_author_books { |row| nested << row }
      nested.size.should eq(3)
      nested.all?(&.books.nil?).should be_true
    end
  end

  it "executes typed batch inputs in order with optional rows and per-item many results" do
    with_advanced_store do |queries, _, _|
      input = [Example::Store::BatchCreateAuthorsParams.new("First", nil), Example::Store::BatchCreateAuthorsParams.new("Second", "Bio")]
      authors = queries.batch_create_authors(input.each)
      authors.map(&.name).should eq(["First", "Second"])
      results = queries.batch_rename_authors([Example::Store::BatchRenameAuthorsParams.new("Renamed", authors[0].id), Example::Store::BatchRenameAuthorsParams.new("Missing", 999_i64)])
      results.map(&.rows_affected).should eq([1_i64, 0_i64])
      lookups = [Example::Store::BatchFindAuthorsParams.new("Renamed"), Example::Store::BatchFindAuthorsParams.new("Missing")]
      queries.batch_find_authors?(lookups).map(&.try(&.name)).should eq(["Renamed", nil])
      optional = [] of String?
      queries.batch_find_authors?(lookups) { |row| optional << row.try(&.name) }
      optional.should eq(["Renamed", nil])
      expect_raises(DB::NoResultsError) { queries.batch_find_authors(lookups) }
      groups = queries.batch_list_authors([Example::Store::BatchListAuthorsParams.new(authors[0].id), Example::Store::BatchListAuthorsParams.new(999_i64)])
      groups.map(&.size).should eq([2, 0])
      streamed = [] of Int32
      queries.batch_list_authors([Example::Store::BatchListAuthorsParams.new(0_i64)]) { |group| streamed << group.size }
      streamed.should eq([2])
      lists = [Example::Store::BatchAuthorsByListParams.new([authors[1].id]), Example::Store::BatchAuthorsByListParams.new([authors[0].id, authors[1].id])]
      queries.batch_authors_by_list(lists).map(&.size).should eq([1, 2])
      queries.batch_create_authors([] of Example::Store::BatchCreateAuthorsParams).should be_empty
      queries.batch_rename_authors([] of Example::Store::BatchRenameAuthorsParams) { |_| fail "empty batch" }
    end
  end

  it "enforces batch one-row cardinality and keeps the transaction usable after callback errors" do
    with_advanced_store do |queries, _, _|
      2.times { queries.create_author(name: "Duplicate", bio: nil) }
      input = [Example::Store::BatchFindAuthorsParams.new("Duplicate")]
      expect_raises(DB::Error, /more than one row/) { queries.batch_find_authors(input) }
      expect_raises(DB::Error, /more than one row/) { queries.batch_find_authors?(input) }
      expect_raises(ArgumentError, "batch callback failed") do
        queries.batch_create_authors([Example::Store::BatchCreateAuthorsParams.new("Created", nil)]) { |_| raise ArgumentError.new("batch callback failed") }
      end
      queries.count_authors.total.should eq(3)
      queries.transaction do |nested|
        nested.batch_create_authors([Example::Store::BatchCreateAuthorsParams.new("Rolled back", nil)])
        raise DB::Rollback.new
      end
      queries.find_author_by_name?(name: "Rolled back").should be_nil
    end
  end

  it "imports through COPY with exact text escaping, nulls and empty inputs" do
    with_advanced_store do |queries, _, _|
      values = [Example::Store::CopyAuthorsParams.new("tab\t newline\n quote\" 世界", "\\N"), Example::Store::CopyAuthorsParams.new("", nil), Example::Store::CopyAuthorsParams.new("\\.", "")]
      queries.copy_authors(values.each).should eq(3_i64)
      rows = queries.list_authors
      rows.map(&.name).should eq(values.map(&.name))
      rows.map(&.bio).should eq(values.map(&.bio))
      queries.copy_authors([] of Example::Store::CopyAuthorsParams).should eq(0_i64)
    end
  end

  it "imports across multiple batches, including a large row and the final partial batch" do
    with_advanced_store do |queries, _, _|
      chunk = "世界\t\\\r\n" * 120
      values = Array.new(40) { |index| Example::Store::CopyAuthorsParams.new("row #{index}", chunk) }
      values.insert(21, Example::Store::CopyAuthorsParams.new("\\.", chunk * 32))
      values << Example::Store::CopyAuthorsParams.new("tail", nil)
      queries.copy_authors(values.each).should eq(values.size.to_i64)
      queries.list_authors.map { |row| {row.name, row.bio} }.should eq(values.map { |item| {item.name, item.bio} })
    end
  end

  it "runs COPY on a pool and a standalone connection and rolls back source failures" do
    url = ENV["DATABASE_URL"]
    url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
    DB.open(url) do |db|
      queries = Example::Store::Queries.new(db)
      names = ["copy_pool_#{Random.rand(1_000_000)}", "copy_connection_#{Random.rand(1_000_000)}"]
      before = queries.count_authors.total
      begin
        queries.copy_authors([Example::Store::CopyAuthorsParams.new(names[0], nil)]).should eq(1_i64)
        db.using_connection do |connection|
          Example::Store::Queries.new(connection).copy_authors([Example::Store::CopyAuthorsParams.new(names[1], nil)]).should eq(1_i64)
        end
        expect_raises(ArgumentError, "input failed") { queries.copy_authors(BrokenCopySource.new) }
        queries.count_authors.total.should eq(before + 2)
      ensure
        names.each do |name|
          if row = queries.find_author_by_name?(name: name)
            queries.delete_author(id: row.id)
          end
        end
      end
      queries.count_authors.total.should eq(before)
    end
  end

  it "rolls back COPY on source or server errors and releases its savepoint and result" do
    with_advanced_store do |queries, _, _|
      queries.create_author(name: "Keep", bio: nil)
      expect_raises(ArgumentError, "input failed") { queries.copy_authors(BrokenCopySource.new("x" * 20_000)) }
      queries.list_authors.map(&.name).should eq(["Keep"])
      expect_raises(PQ::PQError) { queries.copy_authors([Example::Store::CopyAuthorsParams.new("bad\u0000text", nil)]) }
      queries.count_authors.total.should eq(1)
      queries.copy_authors([Example::Store::CopyAuthorsParams.new("After failure", nil)]).should eq(1_i64)
      queries.count_authors.total.should eq(2)
    end
  end

  it "returns the server COPY count when a trigger suppresses rows" do
    with_advanced_store do |queries, tx, _|
      tx.connection.exec("CREATE FUNCTION pg_temp.skip_author() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.name = 'Skip' THEN RETURN NULL; END IF; RETURN NEW; END $$")
      tx.connection.exec("CREATE TRIGGER skip_author BEFORE INSERT ON authors FOR EACH ROW EXECUTE FUNCTION pg_temp.skip_author()")
      values = [Example::Store::CopyAuthorsParams.new("Skip", nil), Example::Store::CopyAuthorsParams.new("Keep", nil)]
      queries.copy_authors(values).should eq(1_i64)
      queries.list_authors.map(&.name).should eq(["Keep"])
    end
  end

  it "round trips multidimensional arrays, enum labels and UUIDs through ordinary binds and COPY" do
    with_advanced_store do |queries, _, _|
      values = array_values
      row = queries.save_array_sample(**values)
      row.matrix.should eq(values[:matrix])
      row.cube.should eq(values[:cube])
      row.statuses.should eq(values[:statuses])
      row.uuids.should eq(values[:uuids])
      numeric = PG::Numeric.new(1_i16, 0_i16, 0, 0_i16, [123_i16])
      duration = PG::Interval.new(123456_i64, 2, 3)
      moment = Time.utc(2026, 11, 23, 1, 2, 3)
      copy = Example::Store::CopyArraySamplesParams.new(**values.merge(id: 2_i64), data: Bytes[0, 255, 92], payload: JSON.parse("null"), amount: numeric, duration: duration, moment: moment, enabled: false)
      queries.copy_array_samples([copy]).should eq(1_i64)
      imported = queries.get_array_sample(id: 2_i64)
      imported.matrix.should eq(values[:matrix])
      imported.cube.should eq(values[:cube])
      imported.statuses.should eq(values[:statuses])
      imported.uuids.should eq(values[:uuids])
      imported.data.should eq(copy.data)
      imported.payload.should eq(JSON.parse("null"))
      imported.amount.not_nil!.to_s.should eq("123")
      imported.duration.should eq(duration)
      imported.moment.should eq(moment)
      imported.enabled.should be_false
      duplicate = Example::Store::CopyArraySamplesParams.new(**values.merge(id: 3_i64), data: nil, payload: nil, amount: nil, duration: nil, moment: nil, enabled: nil)
      conflict = expect_raises(PQ::PQError) { queries.copy_array_samples([duplicate, copy]) }
      Example::Store.unique_violation?(conflict).should be_true
      Example::Store.deadlock?(conflict).should be_false
      queries.get_array_sample?(id: 3_i64).should be_nil
      queries.create_author(name: "Joined", bio: nil)
      queries.create_author(name: "Joined 2", bio: nil)
      queries.create_author(name: "Missing", bio: nil)
      nested = queries.list_nested_array_samples
      nested[0].array_samples.should eq(row)
      nested[1].array_samples.should eq(imported)
      nested[2].array_samples.should be_nil
    end
  end

  it "handles empty and nullable nested arrays and rejects mismatched dimensions and bounds" do
    with_advanced_store do |queries, tx, _|
      values = array_values
      row = queries.save_array_sample(**values.merge(matrix: [] of Array(Int32?), cube: [] of Array(Array(String?)), statuses: [] of Array(Example::Store::AuthorStatus?), uuids: [] of UUID?))
      row.matrix.should eq([] of Array(Int32?))
      row.cube.should eq([] of Array(Array(String?)))
      row.statuses.should eq([] of Array(Example::Store::AuthorStatus?))
      queries.save_array_sample(**values.merge(matrix: nil, cube: nil, statuses: nil, uuids: nil)).matrix.should be_nil
      tx.connection.exec("UPDATE array_samples SET matrix = ARRAY[1,2] WHERE id=1")
      expect_raises(ArgumentError, /dimensions/) { queries.get_array_sample(id: 1_i64) }
      tx.connection.exec("UPDATE array_samples SET matrix = '[0:0][1:1]={{1}}'::integer[] WHERE id=1")
      expect_raises(ArgumentError, /lower bound 1/) { queries.get_array_sample(id: 1_i64) }
      tx.connection.exec("UPDATE array_samples SET matrix=NULL, statuses=ARRAY['draft']::author_status[] WHERE id=1")
      expect_raises(ArgumentError, /dimensions/) { queries.get_array_sample(id: 1_i64) }
      tx.connection.exec("UPDATE array_samples SET statuses=NULL WHERE id=1")
      queries.get_array_sample(id: 1_i64).statuses.should be_nil
    end
  end

  it "applies enum and custom conversions to list parameters, streamed rows and COPY" do
    with_advanced_store do |_, tx, _|
      typed = Example::TypedStore::Queries.new(tx)
      values = {
        external_id: Example::ExternalId.new(99_i64), parent_id: nil,
        status: Example::TypedStore::AuthorStatus::InProgress, optional_status: nil,
        statuses: [Example::TypedStore::AuthorStatus.from_db(""), nil], audit_status: Example::TypedStore::AuditAuthorStatus::Enabled,
        raw_status: "draft", amount: Example::DecimalValue.new("12345678901234567890.123456789"), optional_amount: nil,
        payload: Example::Document.new(JSON.parse("null")), numbers: Example::NumberList.new([1, nil, 3]), email: Example::Email.new("ada@example.com"),
      }
      typed.copy_typed_records([Example::TypedStore::CopyTypedRecordsParams.new(**values)]).should eq(1_i64)
      found = typed.find_typed_by_list(ids: [values[:external_id]], statuses: [values[:status]])
      found.size.should eq(1)
      found[0].amount.should eq(values[:amount])
      found[0].statuses.should eq(values[:statuses])
      found[0].payload.should eq(values[:payload])
      found[0].numbers.should eq(values[:numbers])
      found[0].email.should eq(values[:email])
      streamed = [] of Example::TypedStore::TypedRecordsRow
      typed.find_typed_by_list(ids: [values[:external_id]], statuses: [values[:status]]) { |row| streamed << row }
      streamed.should eq(found)
    end
  end
end

private def first_streamed_author(queries)
  queries.list_authors { |row| return row }
  raise "no authors"
end
