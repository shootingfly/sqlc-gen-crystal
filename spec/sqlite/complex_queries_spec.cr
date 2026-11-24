require "./spec_helper"

describe "SQLite generated complex queries" do
  it "reads view expressions inside the caller transaction and observes rollback" do
    with_sqlite do |queries|
      id = queries.create_author(name: "fallback", bio: nil).id
      queries.get_author_label(id: id).label.should eq("fallback")
      queries.transaction do |nested|
        second = nested.create_author(name: "second", bio: "你好").id
        nested.get_author_label(id: second).label.should eq("你好")
        raise DB::Rollback.new
      end
      queries.list_authors.size.should eq(1)
      queries.get_author_label?(id: id + 1000).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_author_label(id: id + 1000) }
    end
  end

  it "returns deterministic window positions and releases streamed results after early exit" do
    with_sqlite do |queries|
      queries.list_author_ranks.should be_empty
      ids = 3.times.map { |i| queries.create_author(name: "author #{i}", bio: nil).id }.to_a
      rows = queries.list_author_ranks
      rows.map(&.id).should eq(ids)
      rows.map(&.position).should eq([1_i64, 2_i64, 3_i64])
      seen = [] of Int64
      queries.list_author_ranks { |row| seen << row.id; break }
      seen.should eq([ids.first])
      queries.list_author_ranks.size.should eq(3)
    end
  end

  it "binds recursive query parameters and carries timeout and observation controls" do
    with_sqlite do |queries|
      events = [] of Example::SQLiteStore::QueryEvent
      observer = ->(event : Example::SQLiteStore::QueryEvent) { events << event; nil }
      controlled = queries.with_timeout(1.second).with_observer(observer)
      params = Example::SQLiteStore::RecursiveStepsParams.new(4_i64)
      controlled.recursive_steps(params).map(&.value).should eq([1_i64, 2_i64, 3_i64, 4_i64])
      events.size.should eq(1)
      events.first.query_name.should eq("RecursiveSteps")
      events.first.success?.should be_true
      controlled.recursive_steps(maximum: 1_i64).map(&.value).should eq([1_i64])
    end
  end
end
