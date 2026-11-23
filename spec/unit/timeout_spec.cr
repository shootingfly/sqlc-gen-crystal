require "../spec_helper"

describe "server statement timeout generation" do
  it "reserves the timeout builder and configuration getter with query context" do
    %w(WithTimeout StatementTimeout).each do |name|
      query = {name: name, filename: "timeouts.sql", cmd: ":exec", text: "DELETE FROM authors"}
      expect_raises(CrSQL::Error, /timeouts.sql: query .* duplicated or reserved/) do
        generated_source(request_with([query].to_json))
      end
    end
  end

  it "keeps business parameters named like the runtime executor independent" do
    query = {name: "GetValue", cmd: ":one", text: "SELECT $1", params: [
      {number: 1, column: {name: "__crsql_executor", type: {name: "text"}, not_null: true}},
    ], columns: [{name: "value", type: {name: "text"}, not_null: true}]}
    source = generated_source(request_with([query].to_json))
    source.should contain("__crsql_execute do |__crsql_executor_|")
    source.should contain("__crsql_executor_.query_one(GET_VALUE_SQL, __crsql_executor)")
  end
end
