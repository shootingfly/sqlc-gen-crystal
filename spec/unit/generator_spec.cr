require "../spec_helper"

describe SqlcGenCrystal do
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
    source.should contain("Queries.new(transaction)")
  end

  it "rejects unsupported types with the query source" do
    request = request_with(<<-JSON)
      [{"name":"GetShape","filename":"shapes.sql","cmd":":one","text":"SELECT shape",
        "columns":[{"name":"shape","type":{"schema":"public","name":"shape"}}]}]
      JSON
    expect_raises(SqlcGenCrystal::Error, /shapes.sql: query GetShape: Unsupported database type public.shape/) do
      SqlcGenCrystal.generate(request)
    end
  end

  it "rejects names that collide after normalization" do
    request = request_with(<<-JSON)
      [{"name":"GetURL","cmd":":exec","text":"DELETE FROM a"},
       {"name":"GetUrl","cmd":":exec","text":"DELETE FROM b"}]
      JSON
    expect_raises(SqlcGenCrystal::Error, /duplicated or reserved/) { SqlcGenCrystal.generate(request) }
  end

  it "rejects result names that collide after removing underscores" do
    request = request_with(<<-JSON)
      [{"name":"Foo","cmd":":exec","text":"DELETE FROM a"},
       {"name":"Foo_","cmd":":exec","text":"DELETE FROM b"}]
      JSON
    expect_raises(SqlcGenCrystal::Error, /result type FooRow is duplicated/) { SqlcGenCrystal.generate(request) }
  end

  it "rejects unsupported engines, annotations and misspelled options" do
    expect_raises(SqlcGenCrystal::Error, /Only PostgreSQL/) do
      SqlcGenCrystal.generate(request_with("[]", engine: "sqlite"))
    end
    expect_raises(SqlcGenCrystal::Error, /Unsupported query annotation/) do
      SqlcGenCrystal.generate(request_with(%([{"name":"Copy","cmd":":copyfrom","text":"COPY x"}])))
    end
    expect_raises(SqlcGenCrystal::Error, /Invalid plugin options/) do
      SqlcGenCrystal.generate(request_with("[]", %({"modul":"Typo"})))
    end
  end

  it "reserves the transaction convenience method" do
    expect_raises(SqlcGenCrystal::Error, /duplicated or reserved/) do
      SqlcGenCrystal.generate(request_with(%([{"name":"Transaction","cmd":":exec","text":"DELETE FROM a"}])))
    end
  end

  it "rejects invalid module names and missing parameter positions" do
    expect_raises(SqlcGenCrystal::Error, /Crystal constant path/) do
      SqlcGenCrystal.generate(request_with("[]", %({"module":"bad; code"})))
    end
    request = request_with(<<-JSON)
      [{"name":"Delete","cmd":":exec","text":"DELETE FROM a WHERE id=$2",
        "params":[{"number":2,"column":{"name":"id","type":{"name":"int8"}}}]}]
      JSON
    expect_raises(SqlcGenCrystal::Error, /contiguous and unique/) { SqlcGenCrystal.generate(request) }
  end

  it "escapes interpolations in database query text" do
    query = {name: "Literal", cmd: ":one", text: "SELECT '\#{raise \"injected\"}'", columns: [{name: "value", type: {name: "text"}}]}
    source = generated_source(request_with([query].to_json))
    source.should contain("\\\#{")
  end
end
