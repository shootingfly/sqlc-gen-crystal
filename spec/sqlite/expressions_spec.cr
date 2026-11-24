require "./spec_helper"

describe "SQLite expression results" do
  it "preserves nullable empty aggregates, cases, coalescing and outer joins" do
    with_sqlite do |queries|
      empty = queries.author_stats
      empty.total.should eq(0)
      empty.sum_id.should be_nil
      empty.average_id.should be_nil
      first = queries.create_author(name: "first", bio: nil).id
      second = queries.create_author(name: "second", bio: "你好").id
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

  it "reads extracted scalars and treats missing paths and document null as database null" do
    with_sqlite do |queries|
      id = queries.create_author(name: "document", bio: %({"number":42,"text":"你好"})).id
      row = queries.author_document_fields(id: id)
      row.number_value.should eq(42)
      row.text_value.should eq("你好")
      {"{}", %({"number":null,"text":null})}.each do |document|
        id = queries.create_author(name: "missing or null", bio: document).id
        row = queries.author_document_fields(id: id)
        row.number_value.should be_nil
        row.text_value.should be_nil
      end
    end
  end
end
