require "./spec_helper"

describe "MySQL expression results" do
  it "reads size-specific binary values in binary and text protocols without losing zero bytes" do
    with_mysql do |_, tx|
      connection = tx.connection
      connection.exec("CREATE TEMPORARY TABLE expression_blobs (tiny TINYBLOB, medium MEDIUMBLOB, large LONGBLOB)")
      begin
        payload = Bytes[0, 255, 42, 0]
        connection.exec("INSERT INTO expression_blobs VALUES (?, ?, ?)", payload, payload, payload)
        connection.query("SELECT * FROM expression_blobs") do |rs|
          rs.move_next.should be_true
          3.times { rs.read(Bytes).should eq(payload) }
        end
        connection.unprepared.query("SELECT * FROM expression_blobs") do |rs|
          rs.move_next.should be_true
          3.times { rs.read(Bytes).should eq(payload) }
        end
      ensure
        connection.exec("DROP TEMPORARY TABLE expression_blobs")
      end
    end
  end

  it "preserves nullable empty aggregates and explicit numeric result types" do
    with_mysql do |queries|
      empty = queries.author_stats
      empty.total.should eq(0)
      empty.sum_id.should be_nil
      empty.average_id.should be_nil
      first = queries.create_author(name: "first", bio: nil)
      second = queries.create_author(name: "second", bio: "你好")
      stats = queries.author_stats
      stats.total.should eq(2)
      stats.sum_id.should eq(first + second)
      stats.average_id.should eq((first + second) / 2.0)
      rows = queries.author_expressions
      rows.first.label.should eq("first")
      rows.first.bio_length.should be_nil
      rows.first.next_bio.should eq("你好")
      rows.last.bio_length.should eq(2)
      rows.last.next_bio.should be_nil
    end
  end

  it "distinguishes extracted values, missing paths and document null" do
    with_mysql do |queries, tx|
      id = queries.create_author(name: "document", bio: %({"number":42,"text":"你好"}))
      row = queries.author_document_fields(id: id)
      row.number_value.should eq(42)
      row.text_value.should eq("你好")
      tx.connection.unprepared.query_one("SELECT CAST(JSON_UNQUOTE(JSON_EXTRACT(bio, '$.text')) AS CHAR) FROM authors WHERE id = #{id}", as: String).should eq("你好")
      missing = queries.create_author(name: "missing", bio: "{}")
      row = queries.author_document_fields(id: missing)
      row.number_value.should be_nil
      row.text_value.should be_nil
      null = queries.create_author(name: "null", bio: %({"text":null}))
      queries.author_document_fields(id: null).text_value.should eq("null")
    end
  end
end
