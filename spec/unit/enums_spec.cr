require "../spec_helper"

private def enum_request(enum_name = "status", schema = "public", labels = ["draft", "in-progress", "in progress", "", "中文"])
  {
    settings: {engine: "postgresql"},
    catalog:  {default_schema: "public", schemas: [{name: schema, enums: [{name: enum_name, vals: labels}]}]},
    queries:  [{name: "GetValue", cmd: ":one", text: "SELECT value", columns: [
      {name: "value", type: {schema: schema, name: enum_name}, not_null: true},
    ]}],
  }.to_json
end

describe "database enums" do
  it "keeps original labels while generating valid deterministic Crystal member names" do
    source = generated_source(enum_request)
    source.should contain("enum Status")
    source.should contain("InProgress2")
    source.should contain(%(when "in progress" then InProgress2))
    source.should contain(%(then "中文"))
    source.should contain("def self.from_db(value : ::String)")
    source.should contain("Status.from_db(__sqlc_rs.read(String))")
  end

  it "prefixes non-default-schema enums" do
    generated_source(enum_request(schema: "audit")).should contain("enum AuditStatus")
  end

  it "rejects collisions with query types and generated or builtin constants" do
    %w(queries int64 get_value_row).each do |name|
      expect_raises(CrSQL::Error, /conflicting Crystal constant/) { generated_source(enum_request(name)) }
    end
  end

  it "lets an enum use the unused result name of a write-only query" do
    request = JSON.parse(enum_request("delete_author_row"))
    request["queries"].as_a << JSON.parse(%({"name":"DeleteAuthor","cmd":":exec","text":"DELETE FROM authors"}))
    source = generated_source(request.to_json)
    source.should contain("enum DeleteAuthorRow")
    source.should contain("def delete_author() : Nil")
    source.should_not contain("struct DeleteAuthorRow")
  end

  it "rejects empty enum definitions" do
    expect_raises(CrSQL::Error, /has no labels/) { generated_source(enum_request(labels: [] of String)) }
  end

  it "rejects enum names that would shadow an emitted array decoding helper" do
    request = JSON.parse(enum_request("array_buffer"))
    request["queries"][0]["columns"].as_a << JSON.parse(%({"name":"items","type":{"name":"int4"},"is_array":true,"array_dims":1}))
    expect_raises(CrSQL::Error, /conflicting Crystal constant ArrayBuffer/) { generated_source(request.to_json) }
  end

  it "lets a type override take precedence over enum generation" do
    request = JSON.parse(enum_request)
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({overrides: [{db_type: "public.status", crystal_type: "String"}]}.to_json))
    source = generated_source(request.to_json)
    source.should_not contain("enum Status")
    source.should contain("getter value : String")
    source.should contain("__sqlc_rs.read(String)")
  end

  it "rejects normalized enum name collisions across schemas" do
    request = JSON.parse(enum_request("audit_status"))
    request["catalog"]["schemas"].as_a << JSON.parse(%({"name":"audit","enums":[{"name":"status","vals":["ok"]}]}))
    request["queries"][0]["columns"].as_a << JSON.parse(%({"name":"other","type":{"schema":"audit","name":"status"}}))
    expect_raises(CrSQL::Error, /conflicting Crystal constant AuditStatus/) { generated_source(request.to_json) }
  end

  it "escapes labels containing interpolation, quotes and backslashes" do
    source = generated_source(enum_request(labels: ["\#{not_executed}", "a\"b", "a\\b"]))
    source.should contain("\\\#{not_executed}")
    source.should contain("a\\\"b")
    source.should contain("a\\\\b")
  end
end
