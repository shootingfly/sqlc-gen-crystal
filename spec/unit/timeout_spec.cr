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

describe "MySQL and SQLite execution control generation" do
  it "reserves cancellation builders and getters with query context" do
    %w(mysql sqlite).each do |engine|
      %w(WithCancellation Cancellation).each do |name|
        query = {name: name, filename: "control.sql", cmd: ":exec", text: "DELETE FROM authors"}
        expect_raises(CrSQL::Error, /control.sql: query .* duplicated or reserved/) do
          generated_source(request_with([query].to_json, engine: engine))
        end
      end
    end
  end

  it "classifies native MySQL deadline eligibility through comments and common table expressions" do
    ["SELECT 1", "# comment\n SELECT '?'", "WITH items AS (SELECT 1) SELECT * FROM items",
     "WITH RECURSIVE items(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM items WHERE n<10) SELECT * FROM items"].each do |sql|
      CrSQL::SQL.read_only?(sql).should be_true
    end
    ["INSERT INTO items SELECT 1", "UPDATE items SET value = (SELECT 1)",
     "WITH items AS (SELECT 1) DELETE FROM authors", "EXPLAIN SELECT 1", "SHOW TABLES",
     "SET @value = 'SELECT'", "CALL run_query()"].each do |sql|
      CrSQL::SQL.read_only?(sql).should be_false
    end
  end
end
