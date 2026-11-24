require "./spec_helper"
require "../../examples/sqlite/generated/alternate/queries"

describe "SQLite text byte lengths" do
  it "preserves zero bytes in returning results, nullable text and both single-row methods" do
    with_sqlite do |queries, db|
      {"a\0b", "\0prefix", "suffix\0", "\0", "中文\0é\0🙂", ""}.each do |value|
        created = queries.create_author(name: value, bio: value)
        created.name.should eq(value)
        created.bio.should eq(value)
        queries.get_author(id: created.id).name.should eq(value)
        queries.get_author?(id: created.id).not_nil!.bio.should eq(value)
        db.query_one("SELECT hex(name) FROM authors WHERE id = ?", created.id, as: String).should eq(value.to_slice.hexstring.upcase)
      end
      created = queries.create_author(name: "null bio\0", bio: nil)
      queries.get_author(id: created.id).bio.should be_nil
    end
  end

  it "preserves long multibyte values and advances mixed columns exactly once across generated modules" do
    with_sqlite do |queries, db|
      value = ("中文🙂\0é" * 10_000) + "tail"
      created = queries.create_author(name: value, bio: value)
      alternate = Example::AlternateSQLiteStore::Queries.new(db)
      alternate.get_author(id: created.id).name.should eq(value)
      rows = alternate.list_authors
      rows.map(&.id).should eq([created.id])
      rows.first.bio.should eq(value)
      db.query_one("SELECT name, id, bio, NULL, CAST(x'00ff' AS BLOB) FROM authors") do |rs|
        rs.read(String).should eq(value)
        rs.read(Int64).should eq(created.id)
        rs.read(String?).should eq(value)
        rs.read(String?).should be_nil
        rs.read(Bytes).should eq(Bytes[0, 255])
      end
    end
  end

  it "keeps embedded zero bytes in streamed results on a supplied transaction" do
    with_sqlite do |queries, db|
      db.transaction do |tx|
        bound = queries.with_transaction(tx)
        {"first\0value", "second\0value"}.each { |name| bound.create_author(name: name, bio: name) }
        seen = [] of String
        bound.list_authors { |row| seen << row.name }
        seen.should eq(["first\0value", "second\0value"])
        tx.rollback
      end
      queries.list_authors.should be_empty
    end
  end
end
