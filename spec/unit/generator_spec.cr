require "../spec_helper"

describe CrSQL do
  it "reads sqlc proto field names and emits typed keyword parameters" do
    source = generated_source(request_with(<<-JSON))
      [{"name":"GetAuthor","filename":"query.sql","cmd":":one","text":"SELECT name FROM authors WHERE id = $1",
        "params":[{"number":1,"column":{"name":"id","type":{"schema":"pg_catalog","name":"int8"},"not_null":true}}],
        "columns":[{"name":"name","type":{"name":"text"},"not_null":true}]}]
      JSON
    source.should contain("module Test::Store")
    source.should contain("def get_author(*, id : Int64) : GetAuthorRow")
    source.should contain("def get_author?(*, id : Int64) : GetAuthorRow?")
    source.should contain("__sqlc_rs.read(String)")
    source.should contain("Queries.new(transaction, statement_timeout: statement_timeout, observer: observer)")
    source.should contain("def self.unique_violation?(error : ::Exception) : ::Bool")
    source.should contain(%(CRSQL_UNIQUE_VIOLATION_CODES = {"23505"}))
  end

  it "rejects unsupported types with the query source" do
    request = request_with(<<-JSON)
      [{"name":"GetShape","filename":"shapes.sql","cmd":":one","text":"SELECT shape",
        "columns":[{"name":"shape","type":{"schema":"public","name":"shape"}}]}]
      JSON
    expect_raises(CrSQL::Error, /shapes.sql: query GetShape: Unsupported database type public.shape/) do
      CrSQL.generate(request)
    end
  end

  it "rejects names that collide after normalization" do
    request = request_with(<<-JSON)
      [{"name":"GetURL","cmd":":exec","text":"DELETE FROM a"},
       {"name":"GetUrl","cmd":":exec","text":"DELETE FROM b"}]
      JSON
    expect_raises(CrSQL::Error, /duplicated or reserved/) { CrSQL.generate(request) }
  end

  it "rejects result names that collide after removing underscores" do
    request = request_with(<<-JSON)
      [{"name":"Foo","cmd":":one","text":"SELECT 1","columns":[{"name":"value","type":{"name":"int4"}}]},
       {"name":"Foo_","cmd":":one","text":"SELECT 2","columns":[{"name":"value","type":{"name":"int4"}}]}]
      JSON
    expect_raises(CrSQL::Error, /result type FooRow is duplicated/) { CrSQL.generate(request) }
  end

  it "rejects unsupported engines, annotations and misspelled options" do
    expect_raises(CrSQL::Error, /Only PostgreSQL, MySQL and SQLite/) do
      CrSQL.generate(request_with("[]", engine: "oracle"))
    end
    expect_raises(CrSQL::Error, /Unsupported query annotation/) do
      CrSQL.generate(request_with(%([{"name":"Unknown","cmd":":unsupported","text":"SELECT 1"}])))
    end
    expect_raises(CrSQL::Error, /Invalid plugin options/) do
      CrSQL.generate(request_with("[]", %({"modul":"Typo"})))
    end
  end

  it "reserves the transaction convenience method" do
    expect_raises(CrSQL::Error, /duplicated or reserved/) do
      CrSQL.generate(request_with(%([{"name":"Transaction","cmd":":exec","text":"DELETE FROM a"}])))
    end
  end

  it "rejects invalid module names and missing parameter positions" do
    expect_raises(CrSQL::Error, /Crystal constant path/) do
      CrSQL.generate(request_with("[]", %({"module":"bad; code"})))
    end
    request = request_with(<<-JSON)
      [{"name":"Delete","cmd":":exec","text":"DELETE FROM a WHERE id=$2",
        "params":[{"number":2,"column":{"name":"id","type":{"name":"int8"}}}]}]
      JSON
    expect_raises(CrSQL::Error, /contiguous and unique/) { CrSQL.generate(request) }
  end

  it "keeps runtime type usage local across successful and failed generations" do
    request = CrSQL::Protocol::Request.from_json(request_with("[]", engine: "mysql"))
    generator = CrSQL::Generator.new(request)
    empty = generator.generate
    request.queries << CrSQL::Protocol::Query.from_json(%({"name":"ReadAmount","cmd":":one","text":"SELECT amount","columns":[{"name":"amount","type":{"name":"decimal"}}]}))
    generator.generate["queries.cr"].should contain(%(require "big"))
    request.queries << CrSQL::Protocol::Query.from_json(%({"name":"ReadShape","cmd":":one","text":"SELECT shape","columns":[{"name":"shape","type":{"name":"geometry"}}]}))
    expect_raises(CrSQL::Error, /Unsupported MySQL database type/) { generator.generate }
    request.queries.clear
    generator.generate.should eq(empty)
  end

  it "escapes interpolations in database query text" do
    query = {name: "Literal", cmd: ":one", text: "SELECT '\#{raise \"injected\"}'", columns: [{name: "value", type: {name: "text"}}]}
    source = generated_source(request_with([query].to_json))
    source.should contain("\\\#{")
  end
end
