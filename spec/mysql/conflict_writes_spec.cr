require "./spec_helper"

describe "MySQL conflict write results" do
  it "preserves insert, update, unchanged and ignored affected-row semantics" do
    with_mysql do |queries|
      id = queries.create_author(name: "seed", bio: nil)
      updated = queries.upsert_author(id: id, name: "unused", updated_name: "updated")
      updated.rows_affected.should eq(2)
      updated.last_insert_id.should eq(id)
      queries.get_author(id: id).name.should eq("updated")
      unchanged = queries.upsert_author(id: id, name: "unused", updated_name: "updated")
      unchanged.rows_affected.should eq(0)
      unchanged.last_insert_id.should eq(0)
      ignored = queries.ignore_author(id: id, name: "ignored")
      ignored.rows_affected.should eq(0)
      ignored.last_insert_id.should eq(0)
      inserted = queries.upsert_author(id: id + 100, name: "inserted", updated_name: "unused")
      inserted.rows_affected.should eq(1)
      inserted.last_insert_id.should eq(id + 100)
      queries.get_author(id: id + 100).name.should eq("inserted")
    end
  end
end
