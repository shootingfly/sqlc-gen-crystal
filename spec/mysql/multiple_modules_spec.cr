require "./spec_helper"
require "../../examples/mysql/generated/alternate/queries"

describe "Multiple generated MySQL modules" do
  it "shares the driver while preserving query modules, transactions and error types" do
    with_mysql do |first, tx|
      second = Example::AlternateMySQLStore::Queries.new(tx)
      id = first.create_author(name: "shared connection", bio: nil)
      second.get_author(id: id).name.should eq("shared connection")
      second.rename_author(id: id, name: "updated")
      first.get_author(id: id).name.should eq("updated")
      expect_raises(Example::MySQLStore::QueryTimeout) { first.with_timeout(5.milliseconds).slow_value }
      expect_raises(Example::AlternateMySQLStore::QueryTimeout) { second.with_timeout(5.milliseconds).slow_value }
      token = Example::AlternateMySQLStore::CancellationToken.new
      token.cancel
      expect_raises(Example::AlternateMySQLStore::QueryCancelled) { second.with_cancellation(token).delete_author(id: id) }
      first.get_author(id: id).name.should eq("updated")
    end
  end
end
