require "../spec_helper"

private def database_comment_request(*, shared = false)
  JSON.parse({
    settings:       {engine: "postgresql"},
    plugin_options: Base64.strict_encode({module: "Test::Store", emit_table_models: shared, emit_params_struct: true}.to_json),
    catalog:        {
      default_schema: "tenant",
      schemas:        [{name: "tenant", tables: [{rel: {name: "users"}, comment: "用户表", columns: [
        {name: "id", type: {name: "int8"}, not_null: true},
        {name: "name", type: {name: "text"}, not_null: true, comment: "用户名称"},
      ]}]}],
    },
    queries: [{name: "GetUser", cmd: ":one", text: "SELECT id, name FROM users WHERE name = $1",
               params: [{number: 1, column: {name: "lookup", original_name: "name", table: {name: "users"}, type: {name: "text"}, not_null: true}}],
               columns: [
                 {name: "id", original_name: "id", table: {name: "users"}, type: {name: "int8"}, not_null: true},
                 {name: "name", original_name: "name", table: {name: "users"}, type: {name: "text"}, not_null: true},
               ]}],
  }.to_json)
end

describe "database comment generation" do
  it "documents complete query results and resolves result and parameter columns from the catalog" do
    source = generated_source(database_comment_request.to_json)
    source.should contain("# 用户表\n  struct GetUserRow")
    source.should contain("getter id : Int64\n    # 用户名称\n    getter name : String")
    source.should contain("struct GetUserParams\n    # 用户名称\n    getter lookup : String")
    source.should_not contain("# 用户表\n  struct GetUserParams")
  end

  it "follows physical columns through aliases and renames without changing the original types" do
    request = database_comment_request
    request["queries"][0]["columns"][1].as_h["name"] = JSON::Any.new("label")
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({emit_params_struct: true, rename: {get_user_row: "Person", get_user_params: "Input", label: "caption", lookup: "needle"}}.to_json))
    source = generated_source(request.to_json)
    source.should contain("# 用户表\n  struct Person")
    source.should contain("# 用户名称\n    getter caption : String")
    source.should contain("struct Input\n    # 用户名称\n    getter needle : String")
  end

  it "uses stable catalog comments for shared and embedded table records" do
    request = database_comment_request(shared: true)
    request["queries"][0]["columns"][1].as_h["comment"] = JSON::Any.new("Query-specific text")
    request["queries"].as_a << JSON.parse(%({"name":"Nested","cmd":":many","text":"SELECT sqlc.embed(users)","columns":[{"name":"users","type":{"name":""},"embed_table":{"name":"users"}}]}))
    source = generated_source(request.to_json)
    source.scan("# 用户表\n  struct UsersRow").size.should eq(1)
    source.should contain("# 用户名称\n    getter name : String")
    source.should contain("# 用户表\n    getter users : UsersRow?")
    source.should_not contain("Query-specific text")
    # An embedded record generated before the flat result has the same metadata.
    request["queries"].as_a.reverse!
    reversed = generated_source(request.to_json)
    reversed.should contain("# 用户表\n  struct UsersRow")
    reversed.should contain("# 用户名称\n    getter name : String")
  end

  it "documents embedded tables when table model reuse is disabled" do
    request = database_comment_request
    request["queries"].as_a << JSON.parse(%({"name":"Nested","cmd":":many","text":"SELECT sqlc.embed(users)","columns":[{"name":"users","type":{"name":""},"embed_table":{"name":"users"}}]}))
    source = generated_source(request.to_json)
    source.should contain("# 用户表\n  struct UsersRow")
    source.should contain("# 用户表\n  struct GetUserRow")
  end

  it "keeps schemas distinct and avoids attributing a joined or partial result to a whole table" do
    request = database_comment_request
    audit = JSON.parse(request["catalog"]["schemas"][0].to_json)
    audit.as_h["name"] = JSON::Any.new("audit")
    audit["tables"][0].as_h["comment"] = JSON::Any.new("审核用户表")
    audit["tables"][0]["columns"][1].as_h["comment"] = JSON::Any.new("审核名称")
    request["catalog"]["schemas"].as_a << audit
    request["queries"][0]["columns"][1]["table"].as_h["schema"] = JSON::Any.new("audit")
    source = generated_source(request.to_json)
    source.should_not contain("# 用户表\n  struct GetUserRow")
    source.should_not contain("# 审核用户表\n  struct GetUserRow")
    source.should contain("# 审核名称\n    getter name : String")
    request["queries"][0]["columns"].as_a.shift
    generated_source(request.to_json).should_not contain("# 审核用户表\n  struct GetUserRow")
  end

  it "prefers explicit field comments and does not guess the source of expressions or unknown origins" do
    request = database_comment_request
    request["queries"][0]["columns"][1].as_h["comment"] = JSON::Any.new("Explicit description")
    generated_source(request.to_json).should contain("# Explicit description\n    getter name : String")
    request["queries"][0]["columns"][1].as_h.delete("comment")
    request["queries"][0]["columns"][1].as_h.delete("table")
    generated_source(request.to_json).should_not contain("# 用户名称\n    getter name : String")
    request["queries"][0]["columns"][1].as_h["table"] = JSON.parse(%({"name":"missing"}))
    generated_source(request.to_json).should_not contain("# 用户名称\n    getter name : String")
    request.as_h.delete("catalog")
    generated_source(request.to_json).should_not contain("# 用户名称")
  end

  it "documents renamed and schema-prefixed enums without emitting unused enum definitions" do
    request = database_comment_request
    request["catalog"]["schemas"][0].as_h["enums"] = JSON.parse(%([{"name":"status","vals":["draft"],"comment":"用户状态"},{"name":"unused","vals":["hidden"],"comment":"Unused text"}]))
    request["queries"][0]["columns"][1].as_h["type"] = JSON.parse(%({"schema":"tenant","name":"status"}))
    request.as_h["plugin_options"] = JSON::Any.new(Base64.strict_encode({rename: {status: "PublicationStatus"}}.to_json))
    source = generated_source(request.to_json)
    source.should contain("# 用户状态\n  enum PublicationStatus")
    source.should_not contain("Unused text")
    request["catalog"].as_h["default_schema"] = JSON::Any.new("public")
    source = generated_source(request.to_json)
    source.should contain("# 用户状态\n  enum TenantStatus")
  end

  it "renders multiline Unicode comments safely, normalizes newlines and preserves blank lines and indentation" do
    output = String.build { |io| CrSQL::Documentation.emit(io, "说明\r\n\r第二行\n  \#{not_code}  \n{{ raise \"not_code\" }}", "    ") }
    output.should eq("    # 说明\n    #\n    # 第二行\n    #   \#{not_code}\n    # {{ raise \"not_code\" }}\n")
    String.build { |io| CrSQL::Documentation.emit(io, "", "  ") }.should be_empty
  end
end
