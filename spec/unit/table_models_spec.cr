require "../spec_helper"

private def table_model_request(*, enabled = true)
  fields = JSON.parse(%([{"name":"id","type":{"name":"int8"},"not_null":true,"table":{"name":"users"}}, {"name":"name","type":{"name":"text"},"not_null":false,"table":{"name":"users"}}]))
  JSON.parse({
    settings:       {engine: "postgresql"},
    plugin_options: Base64.strict_encode({module: "Test::Store", emit_table_models: enabled}.to_json),
    catalog:        {default_schema: "public", schemas: [{name: "public", tables: [{rel: {name: "users"}, columns: fields}]}]},
    queries:        [
      {name: "ListUsers", cmd: ":many", text: "SELECT * FROM users", columns: fields},
      {name: "GetUser", cmd: ":one", text: "SELECT * FROM users LIMIT 1", columns: fields},
    ],
  }.to_json)
end

describe "optional table result models" do
  it "reuses complete table rows across strict, nullable and list methods" do
    source = generated_source(table_model_request.to_json)
    source.scan(/struct UsersRow/).size.should eq(1)
    source.should contain("def list_users() : Array(UsersRow)")
    source.should contain("def get_user() : UsersRow")
    source.should contain("def get_user?() : UsersRow?")
    source.should_not contain("struct ListUsersRow")
  end

  it "preserves per-query models by default" do
    source = generated_source(table_model_request(enabled: false).to_json)
    source.should contain("struct ListUsersRow")
    source.should contain("struct GetUserRow")
  end

  it "distinguishes tables with the same name across schemas and normalizes the default schema" do
    request = table_model_request
    audit = JSON.parse(request["catalog"]["schemas"][0].to_json)
    audit.as_h["name"] = JSON::Any.new("audit")
    audit["tables"][0]["columns"][0].as_h["comment"] = JSON::Any.new("Audit identifier")
    request["catalog"]["schemas"].as_a.unshift(audit)
    request["queries"][0]["columns"][0]["table"].as_h["schema"] = JSON::Any.new("public")
    request["queries"][1]["columns"].as_a.each do |column|
      column["table"].as_h["schema"] = JSON::Any.new("audit")
    end
    source = generated_source(request.to_json)
    source.should contain("def list_users() : Array(UsersRow)")
    source.should contain("def get_user() : AuditUsersRow")
    source.should contain("# Audit identifier\n    getter id")
  end

  it "rebuilds catalog and query name indexes when a generator is reused" do
    request = CrSQL::Protocol::Request.from_json(table_model_request.to_json)
    generator = CrSQL::Generator.new(request)
    generator.generate["queries.cr"].should contain("def get_user() : UsersRow")
    request.catalog.not_nil!.schemas[0].tables.clear
    generator.generate["queries.cr"].should contain("def get_user() : GetUserRow")
    request.catalog.not_nil!.schemas[0].tables << CrSQL::Protocol::Table.from_json(table_model_request["catalog"]["schemas"][0]["tables"][0].to_json)
    request.queries << CrSQL::Protocol::Query.from_json(%({"name":"Users","cmd":":one","text":"SELECT 1","columns":[{"name":"value","type":{"name":"int4"}}]}))
    expect_raises(CrSQL::Error, /result type UsersRow is duplicated/) { generator.generate }
    request.queries.pop
    generator.generate["queries.cr"].should contain("def get_user() : UsersRow")
  end

  it "requires exact order, nullability, names and origins" do
    ["partial", "nullable", "alias", "unknown_origin", "different_table", "reordered", "aliased_origin"].each do |change|
      request = table_model_request
      columns = request["queries"][1]["columns"].as_a
      case change
      when "aliased_origin"  then columns[0].as_h["original_name"] = JSON::Any.new("other_id")
      when "partial"         then columns.pop
      when "nullable"        then columns[0].as_h["not_null"] = JSON::Any.new(false)
      when "alias"           then columns[0].as_h["name"] = JSON::Any.new("other_id")
      when "unknown_origin"  then columns[0].as_h.delete("table")
      when "different_table" then columns[0]["table"].as_h["name"] = JSON::Any.new("admins")
      when "reordered"       then columns.reverse!
      end
      generated_source(request.to_json).should contain("struct GetUserRow"), change
    end
  end

  it "allows a query to share the table model even when its default result name matches" do
    request = table_model_request
    request["queries"][1].as_h["name"] = JSON::Any.new("Users")
    source = generated_source(request.to_json)
    source.scan(/struct UsersRow/).size.should eq(1)
    source.should contain("def users() : UsersRow")
  end

  it "rejects actual table and query result type collisions in either order" do
    request = table_model_request
    query = request["queries"][1]
    query.as_h["name"] = JSON::Any.new("Users")
    query["columns"].as_a.pop
    expect_raises(CrSQL::Error, /result type UsersRow is duplicated/) { generated_source(request.to_json) }
    request["queries"].as_a.reverse!
    expect_raises(CrSQL::Error, /Table result type UsersRow collides with a query result type/) { generated_source(request.to_json) }
  end

  it "does not share a table model when matching target types use different wire types or converters" do
    request = table_model_request
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({
      emit_table_models: true,
      overrides:         [
        {db_type: "int8", crystal_type: "Domain::Id", converter: "Domain::WideId"},
        {db_type: "int4", crystal_type: "Domain::Id", converter: "Domain::NarrowId"},
      ],
    }.to_json))
    request["queries"][1]["columns"][0]["type"].as_h["name"] = JSON::Any.new("int4")
    source = generated_source(request.to_json)
    source.should contain("struct UsersRow")
    source.should contain("struct GetUserRow")
  end

  it "does not register the enum of a discarded table model" do
    table = {name: "items", schema: "public"}
    request = {
      settings:       {engine: "postgresql"},
      plugin_options: Base64.strict_encode({emit_table_models: true}.to_json),
      catalog:        {schemas: [{
        name:   "public",
        enums:  [{name: "queries", vals: ["draft"]}],
        tables: [{rel: table, columns: [{name: "status", type: {schema: "public", name: "queries"}, not_null: true}]}],
      }]},
      queries: [{
        name:    "ListItems",
        cmd:     ":many",
        text:    "SELECT status::text AS status FROM items",
        columns: [{name: "status", type: {name: "text"}, not_null: true, table: table}],
      }],
    }
    source = generated_source(request.to_json)
    source.should contain("struct ListItemsRow")
    source.should contain("getter status : String")
    source.should_not contain("enum Queries")
  end
end
