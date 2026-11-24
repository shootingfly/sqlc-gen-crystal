require "./spec_helper"

describe "SQLite conflict writes and returning" do
  it "distinguishes upsert rows from ignored inserts in both single-row methods" do
    with_sqlite do |queries|
      queries.upsert_author(id: 1_i64, name: "created").name.should eq("created")
      queries.upsert_author(id: 1_i64, name: "updated").name.should eq("updated")
      queries.ignore_author?(id: 1_i64, name: "ignored").should be_nil
      expect_raises(DB::NoResultsError) { queries.ignore_author(id: 1_i64, name: "ignored") }
      ignored = queries.ignore_author_result(id: 1_i64, name: "ignored")
      ignored.rows_affected.should eq(0)
      # DO NOTHING does not reset sqlite3_last_insert_rowid().
      ignored.last_insert_id.should eq(1)
      queries.get_author(id: 1_i64).name.should eq("updated")
      queries.ignore_author(id: 2_i64, name: "inserted").id.should eq(2)
    end
  end

  it "finishes all writes on early returning exit and reports pre-trigger values" do
    with_sqlite do |queries, db|
      3.times { |i| queries.upsert_author(id: i.to_i64 + 1, name: "before") }
      db.exec("CREATE TRIGGER author_suffix AFTER UPDATE ON authors BEGIN UPDATE authors SET bio = 'triggered' WHERE id = NEW.id; END")
      seen = [] of Int64
      queries.rename_all_authors(name: "after") do |row|
        row.bio.should be_nil
        seen << row.id
        break
      end
      seen.size.should eq(1)
      queries.list_authors.map(&.name).should eq(["after"] * 3)
      queries.list_authors.map(&.bio).should eq(["triggered"] * 3)
    end
  end

  it "rolls back all returning writes when their caller transaction fails" do
    with_sqlite do |queries|
      queries.create_author(name: "original", bio: nil)
      queries.transaction do |tx|
        tx.rename_all_authors(name: "temporary") { break }
        raise DB::Rollback.new
      end
      queries.list_authors.first.name.should eq("original")
    end
  end
end
