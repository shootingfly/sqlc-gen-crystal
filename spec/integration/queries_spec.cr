require "spec"
require "../../examples/postgresql/generated/queries"

alias Store = Example::Store

DATABASE_URL = ENV["DATABASE_URL"]? || raise "Set DATABASE_URL to a dedicated test database before running integration specs"

private def single_connection_url
  DATABASE_URL + (DATABASE_URL.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
end

private def with_store(&)
  DB.open(single_connection_url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors, array_values, document_values RESTART IDENTITY")
      yield Store::Queries.new(tx.connection), db
      tx.rollback
    end
  end
end

describe Store::Queries do
  it "reads and writes nullable values and enforces row cardinality" do
    with_store do |queries, _|
      queries.list_authors.should be_empty
      queries.get_author?(id: 999_i64).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_author(id: 999_i64) }

      author = queries.create_author(name: "Ada", bio: nil)
      author.bio.should be_nil
      author.active.should be_true
      queries.get_author(id: author.id).name.should eq("Ada")
      queries.create_author(name: "Ada", bio: "Second author")
      expect_raises(DB::Error, /more than one row/) { queries.find_author_by_name?(name: "Ada") }
      expect_raises(DB::Error, /more than one row/) { queries.find_author_by_name(name: "Ada") }
      # These calls also prove failed cardinality checks release result sets.
      queries.list_authors.size.should eq(2)
      queries.count_authors.total.should eq(2)
      queries.count_authors?.not_nil!.total.should eq(2)
      queries.create_author?(name: "Optional", bio: nil).should_not be_nil
    end
  end

  it "executes all mutation annotations" do
    with_store do |queries, _|
      author = queries.create_author(name: "Before", bio: "Biography")
      queries.rename_author(id: author.id, name: "After").should eq(1_i64)
      queries.rename_author(id: 999_i64, name: "Missing").should eq(0_i64)
      queries.deactivate_author(id: author.id).should be_nil
      queries.get_author(id: author.id).active.should be_false
      queries.delete_author(id: author.id).rows_affected.should eq(1_i64)
    end
  end

  it "decodes outer joins, aggregates, arrays and literal interpolations" do
    with_store do |queries, _|
      author = queries.create_author(name: "Author", bio: nil)
      row = queries.list_author_books.first
      row.author_id.should eq(author.id)
      row.book_id.should be_nil
      row.title.should be_nil
      book = queries.create_book(author_id: author.id, title: "A book")
      queries.list_author_books.first.book_id.should eq(book.id)
      queries.create_book?(author_id: author.id, title: "Optional book").should_not be_nil
      queries.find_authors_by_ids(ids: [author.id, nil]).size.should eq(1)
      queries.find_authors_by_ids(ids: [author.id]).size.should eq(1)
      queries.echo_array(items: [1, nil, 3]).items.should eq([1, nil, 3])
      queries.echo_array(items: [] of Int32?).items.should eq([] of Int32?)
      queries.echo_nullable_array(items: nil).items.should be_nil
      queries.echo_nullable_array?(items: nil).not_nil!.items.should be_nil
      queries.echo_array?(items: [1, nil]).not_nil!.items.should eq([1, nil])
      queries.literal_text.value.should eq("\#{not_crystal_code}")
      queries.literal_text?.not_nil!.value.should eq("\#{not_crystal_code}")
    end
  end

  it "round trips every supported scalar type without losing numeric precision" do
    with_store do |queries, _|
      time = Time.utc(2026, 11, 20, 1, 2, 3)
      uuid = UUID.new("550e8400-e29b-41d4-a716-446655440000")
      # Fetch a driver value once, then pass it through the generated method.
      DB.open(DATABASE_URL) do |db|
        numeric = db.query_one("SELECT 12345678901234567890.123456789::numeric", &.read(PG::Numeric))
        interval = PG::Interval.new(123456_i64, 2, 3)
        json = JSON.parse(%({"hello":"世界"}))
        args = {
          small_value: 7_i16, integer_value: 123, big_value: 1234567890123_i64,
          real_value: 1.25_f32, double_value: 2.5_f64, bool_value: false,
          text_value: "quote ' and 世界", bytes_value: Bytes[0, 255, 1],
          date_value: time, timestamp_value: time, zoned_value: time,
          uuid_value: uuid, json_value: json, jsonb_value: json,
          numeric_value: numeric, interval_value: interval,
        }
        row = queries.round_trip_types(**args)
        queries.round_trip_types?(**args).should_not be_nil
        row.small_value.should eq(7_i16)
        row.integer_value.should eq(123)
        row.big_value.should eq(1234567890123_i64)
        row.real_value.should eq(1.25_f32)
        row.double_value.should eq(2.5_f64)
        row.bool_value.should be_false
        row.text_value.should eq("quote ' and 世界")
        row.bytes_value.should eq(Bytes[0, 255, 1])
        row.date_value.should eq(time.at_beginning_of_day)
        row.timestamp_value.should eq(time)
        row.zoned_value.should eq(time)
        row.uuid_value.should eq(uuid)
        row.json_value.should eq(json)
        row.jsonb_value.should eq(json)
        row.numeric_value.to_s.should eq("12345678901234567890.123456789")
        row.interval_value.should eq(interval)
      end
    end
  end

  it "distinguishes database null from a document containing null" do
    with_store do |queries, _|
      queries.echo_nullable_document(payload: nil).payload.should be_nil
      queries.echo_nullable_document(payload: JSON.parse("null")).payload.should eq(JSON.parse("null"))
      queries.echo_nullable_document?(payload: JSON.parse(%({"ok":true}))).not_nil!.payload.should eq(JSON.parse(%({"ok":true})))
    end
  end

  it "round trips supported one-dimensional arrays" do
    with_store do |queries, _|
      numeric = PG::Numeric.new(1_i16, 0_i16, 0, 0_i16, [123_i16])
      time = Time.utc(2026, 11, 20)
      args = {
        small_values: [1_i16, nil], big_values: [2_i64, nil],
        real_values: [1.25_f32, nil], double_values: [2.5_f64, nil],
        bool_values: [false, true, nil], text_values: ["a,b", "quote\"\\", "世界", "NULL", nil],
        date_values: [time, nil], timestamp_values: [time, nil], zoned_values: [time, nil],
        numeric_values: [numeric, nil],
      }
      row = queries.round_trip_arrays(**args)
      row.small_values.should eq(args[:small_values])
      row.big_values.should eq(args[:big_values])
      row.real_values.should eq(args[:real_values])
      row.double_values.should eq(args[:double_values])
      row.bool_values.should eq(args[:bool_values])
      row.text_values.should eq(args[:text_values])
      row.date_values.should eq(args[:date_values])
      row.timestamp_values.should eq(args[:timestamp_values])
      row.zoned_values.should eq(args[:zoned_values])
      row.numeric_values.first.not_nil!.to_s.should eq("123")
      row.numeric_values.last.should be_nil
      queries.round_trip_arrays?(**args).should_not be_nil
    end
  end

  it "compiles escaped fields and parameters without shadowing generated locals" do
    with_store do |queries, _|
      row = queries.unusual_names(rs: "reserved", __sqlc_rs: "method")
      row.class_.should eq("reserved")
      row.to_s_.should eq("method")
      row.user_id.should eq(1)
      row.user_id_2.should eq(2)
      row._3d.should eq(3)
      queries.unusual_names?(rs: "reserved", __sqlc_rs: "method").should_not be_nil
    end
  end

  it "keeps generated queries on the transaction connection and rolls back" do
    DB.open(single_connection_url) do |db|
      before = Store::Queries.new(db).count_authors.total
      db.transaction do |outer|
        outer.connection.exec("TRUNCATE books, authors RESTART IDENTITY")
        queries = Store::Queries.new(db)
        transactional = queries.with_transaction(outer)
        author = transactional.create_author(name: "Rollback", bio: nil)
        transactional.create_book(author_id: author.id, title: "Rollback book")
        transactional.count_authors.total.should eq(1)
        outer.rollback
      end
      # Check persisted state using another transaction without altering it.
      db.transaction do |tx|
        queries = Store::Queries.new(tx.connection)
        count = queries.count_authors.total
        count.should eq(before)
        tx.transaction do |nested|
          nested_queries = queries.with_transaction(nested)
          nested_queries.create_author(name: "Nested rollback", bio: nil)
          nested.rollback
        end
        queries.count_authors.total.should eq(count)
        tx.rollback
      end
    end
  end
end
