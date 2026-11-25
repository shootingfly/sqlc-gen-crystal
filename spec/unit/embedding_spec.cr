require "../spec_helper"

private def embedding_request(*, shared = false, schema = "public", non_null = true)
  {
    settings:       {engine: "postgresql"},
    plugin_options: Base64.strict_encode({module: "Test::Store", emit_table_models: shared}.to_json),
    catalog:        {default_schema: "public", schemas: [{name: schema, tables: [{rel: {name: "users"}, columns: [
      {name: "id", type: {name: "int8"}, not_null: non_null},
      {name: "name", type: {name: "text"}, not_null: false},
    ]}]}]},
    queries: [{name: "ListNested", filename: "nested.sql", cmd: ":many", text: "SELECT users.id, users.name", columns: [
      {name: "users", type: {name: ""}, embed_table: {schema: schema, name: "users"}, not_null: false},
    ]}],
  }.to_json
end

describe "embedded records" do
  it "emits reusable table records even when automatic table model reuse is disabled" do
    request = JSON.parse(embedding_request)
    request["queries"][0]["columns"].as_a << request["queries"][0]["columns"][0]
    source = generated_source(request.to_json)
    source.scan(/struct UsersRow/).size.should eq(1)
    source.should contain("getter users : UsersRow?")
    source.should contain("getter users_2 : UsersRow?")
    source.should contain("__crsql_read_users_row(__sqlc_rs), __crsql_read_users_row(__sqlc_rs)")
  end

  it "reads all raw columns before deciding whether the record is absent" do
    source = generated_source(embedding_request)
    source.should contain("__value_0 = rs.read(Int64?)")
    source.should contain("__value_1 = rs.read(String?)")
    source.should contain("return nil if __value_0.nil? && __value_1.nil?")
    source.should contain("UsersRow.new(__value_0.not_nil!, __value_1)")
  end

  it "uses distinct readers when renamed table types normalize to the same method name" do
    request = JSON.parse(embedding_request)
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({
      rename: {users_row: "HTTPRow", teams_row: "HttpRow"},
    }.to_json))
    schema = request["catalog"]["schemas"][0]
    team = JSON.parse(schema["tables"][0].to_json)
    team["rel"].as_h["name"] = JSON::Any.new("teams")
    schema["tables"].as_a << team
    columns = request["queries"][0]["columns"].as_a
    columns << JSON.parse(%({"name":"teams","type":{"name":""},"embed_table":{"name":"teams"}}))

    source = generated_source(request.to_json)
    source.should contain("private def __crsql_read_http_row(rs : DB::ResultSet) : HTTPRow?")
    source.should contain("private def __crsql_read_http_row_2(rs : DB::ResultSet) : HttpRow?")
    source.should contain("ListNestedRow.new(__crsql_read_http_row(__sqlc_rs), __crsql_read_http_row_2(__sqlc_rs))")
  end

  it "keeps flat query models separate by default while reusing nested table models" do
    request = JSON.parse(embedding_request)
    request["queries"].as_a << JSON.parse({name: "ListUsers", cmd: ":many", text: "SELECT id, name FROM users",
                                           columns: request["catalog"]["schemas"][0]["tables"][0]["columns"]}.to_json)
    source = generated_source(request.to_json)
    source.should contain("struct ListUsersRow")
    source.should contain("struct UsersRow")
  end

  it "chooses a declared non-null presence column even when it is not the first field" do
    request = JSON.parse(embedding_request)
    columns = request["catalog"]["schemas"][0]["tables"][0]["columns"]
    columns[0].as_h["not_null"] = JSON::Any.new(false)
    columns[1].as_h["not_null"] = JSON::Any.new(true)
    source = generated_source(request.to_json)
    source.should contain("if __value_1.nil?")
    source.should contain("UsersRow.new(__value_0, __value_1.not_nil!)")
  end

  it "keeps mixed scalar fields and duplicate embedded names in their original order" do
    request = JSON.parse(embedding_request)
    request["queries"][0]["columns"].as_a.unshift(JSON.parse(%({"name":"users","type":{"name":"int4"},"not_null":true})))
    source = generated_source(request.to_json)
    source.should contain("getter users : Int32")
    source.should contain("getter users_2 : UsersRow?")
    source.should contain("ListNestedRow.new(__sqlc_rs.read(Int32), __crsql_read_users_row(__sqlc_rs))")
  end

  it "resolves qualified tables and applies column overrides to their physical columns" do
    request = JSON.parse(embedding_request(schema: "audit"))
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({
      overrides: [{column: "audit.users.id", crystal_type: "Domain::Id", converter: "Domain::IdConverter"}],
    }.to_json))
    source = generated_source(request.to_json)
    source.should contain("struct AuditUsersRow")
    source.should contain("getter id : Domain::Id")
    source.should contain("Domain::IdConverter.from_db(__value_0.not_nil!)")
  end

  it "refuses ambiguous presence detection for entirely nullable tables" do
    expect_raises(CrSQL::Error, /nested.sql: query ListNested: Cannot detect a missing embedded public.users row/) do
      generated_source(embedding_request(non_null: false))
    end
  end

  it "rejects missing catalogs, unknown tables and empty tables" do
    ["missing_catalog", "unknown_table", "empty_table"].each do |kind|
      request = JSON.parse(embedding_request)
      case kind
      when "missing_catalog" then request.as_h.delete("catalog")
      when "unknown_table"   then request["queries"][0]["columns"][0]["embed_table"].as_h["name"] = JSON::Any.new("missing")
      when "empty_table"     then request["catalog"]["schemas"][0]["tables"][0]["columns"].as_a.clear
      end
      expect_raises(CrSQL::Error) { generated_source(request.to_json) }
    end
  end

  it "rejects collisions between embedded table types and query result types" do
    request = JSON.parse(embedding_request)
    request["queries"][0].as_h["name"] = JSON::Any.new("Users")
    expect_raises(CrSQL::Error, /Query result type UsersRow is duplicated/) { generated_source(request.to_json) }
  end

  it "rejects embedded records in parameter positions" do
    request = JSON.parse(embedding_request)
    request["queries"][0].as_h["params"] = JSON.parse(%([{"number":1,"column":{"type":{"name":""},"embed_table":{"name":"users"}}}]))
    expect_raises(CrSQL::Error, /only supported in query result columns/) { generated_source(request.to_json) }
  end

  it "rejects table model names that collide across schemas" do
    request = JSON.parse(embedding_request)
    table = JSON.parse(request["catalog"]["schemas"][0]["tables"][0].to_json)
    table["rel"].as_h["name"] = JSON::Any.new("audit_users")
    request["catalog"]["schemas"][0]["tables"].as_a << table
    audit_table = JSON.parse(request["catalog"]["schemas"][0]["tables"][0].to_json)
    request["catalog"]["schemas"].as_a << JSON.parse({name: "audit", tables: [audit_table]}.to_json)
    request["queries"][0]["columns"].as_a << JSON.parse(%({"name":"first","type":{"name":""},"embed_table":{"name":"audit_users"}}))
    request["queries"][0]["columns"].as_a << JSON.parse(%({"name":"second","type":{"name":""},"embed_table":{"schema":"audit","name":"users"}}))
    expect_raises(CrSQL::Error, /Table result type AuditUsersRow is ambiguous/) { generated_source(request.to_json) }
  end

  it "can generate twice from the same request without retaining model or reader state" do
    generator = CrSQL::Generator.new(CrSQL::Protocol::Request.from_json(embedding_request))
    generator.generate.should eq(generator.generate)
  end
end
