require "../spec_helper"

private def dynamic_request(text = "SELECT id FROM users WHERE id IN ($1) AND name=$2", cmd = ":many")
  query = {name: "FindUsers", filename: "advanced.sql", cmd: cmd, text: text,
           params: [{number: 1, column: {name: "ids", type: {name: "int8"}, not_null: true, is_sqlc_slice: true}},
                    {number: 2, column: {name: "name", type: {name: "text"}, not_null: true}}],
           columns: [{name: "id", type: {name: "int8"}, not_null: true}]}
  request_with([query].to_json)
end

private def copy_request(text = "INSERT INTO users (id, name) VALUES ($2, $1)")
  {name: "CopyUsers", filename: "copy.sql", cmd: ":copyfrom", text: text,
   insert_into_table: {schema: "public", name: "users"},
   params: [{number: 1, column: {name: "name", type: {name: "text"}, not_null: true}},
            {number: 2, column: {name: "id", type: {name: "int8"}, not_null: true}}]}.to_json
end

describe "advanced query generation" do
  it "expands lists and renumbers all placeholders while ignoring quoted and commented text" do
    source = generated_source(dynamic_request(%(SELECT id FROM users WHERE id IN ($1) OR id IN ($1) AND name=$2 AND '$9'='$9' /* $8 */)))
    source.should contain("ids : Array(Int64)")
    source.should contain("must not be empty")
    source.should contain(".concat(__crsql_dynamic_value_0)")
    source.should contain(".push(__crsql_dynamic_value_1)")
    source.should contain("args: __crsql_dynamic_args")
    source.should contain("'$9'='$9' /* $8 */")
    source.should contain("65535")
  end

  it "rejects parameter metadata that does not match real placeholders" do
    expect_raises(CrSQL::Error, /metadata does not match/) { generated_source(dynamic_request("SELECT '$1', $2")) }
    expect_raises(CrSQL::Error, /Unknown parameter/) { generated_source(dynamic_request("SELECT $1,$2,$3")) }
  end

  it "reports an out-of-range placeholder with the query context" do
    expect_raises(CrSQL::Error, "advanced.sql: query FindUsers: Parameter $2147483648 is out of range") do
      generated_source(dynamic_request("SELECT $1, $2, $2147483648"))
    end
    expect_raises(CrSQL::Error, "copy.sql: query CopyUsers: Parameter $2147483648 is out of range") do
      generated_source(request_with("[#{copy_request("INSERT INTO users (id, name) VALUES ($2147483648, $1)")}]"))
    end
  end

  it "binds in parameter order while preserving reordered and repeated placeholder occurrences" do
    request = JSON.parse(dynamic_request("SELECT $2, $1, $2"))
    request["queries"][0]["params"].as_a.reverse!
    source = generated_source(request.to_json)
    source.should match(/\.concat\(__crsql_dynamic_value_0\)\n\s+__crsql_dynamic_slot_2 = [^\n]+\n\s+__crsql_dynamic_args\.push\(__crsql_dynamic_value_1\)/)
    source.scan(/__crsql_dynamic_io << '\$' << \(?__crsql_dynamic_slot_(\d)/).map(&.[1]).should eq(%w(2 1 2 2 1 2))
  end

  it "avoids shadowing parameters that use the generated local prefix" do
    request = JSON.parse(dynamic_request)
    request["queries"][0]["params"][1]["column"].as_h["name"] = JSON::Any.new("__crsql_dynamic_sql")
    generated_source(request.to_json).should contain("__crsql_dynamic___sql = String.build")
  end

  it "offers block-based row streaming alongside materialized many results" do
    source = generated_source(dynamic_request)
    source.should contain("def find_users(*, ids : Array(Int64), name : String, &) : Nil")
    source.should contain("__crsql_executor.query_each(")
    source.should contain("yield FindUsersRow.new(")
  end

  it "supports typed batch inputs and strict and optional single-row results" do
    source = generated_source(dynamic_request(cmd: ":batchone"))
    source.should contain("struct FindUsersParams")
    source.should contain("def find_users(items : Enumerable(FindUsersParams)) : Array(FindUsersRow)")
    source.should contain("def find_users?(items : Enumerable(FindUsersParams), &) : Nil")
    source.should contain("__crsql_executor.query_one?(")
    source.should contain("__crsql_dynamic_value_0 = __crsql_item.ids\n")
  end

  it "uses the selected parameter type and element converter for ordinary and batched lists" do
    options = Base64.strict_encode(%({"overrides":[{"column":"users.ids","crystal_type":"Domain::Id","converter":"Domain::IdConverter"}]}))
    {":many" => "ids", ":batchone" => "__crsql_item.ids"}.each do |command, value|
      request = JSON.parse(dynamic_request(cmd: command))
      request.as_h["plugin_options"] = JSON::Any.new(options)
      column = request["queries"][0]["params"][0]["column"]
      column.as_h["table"] = JSON.parse(%({"name":"users"}))
      column.as_h["not_null"] = JSON::Any.new(false)

      source = generated_source(request.to_json)
      source.should contain("ids : Array(Domain::Id?)")
      source.should contain("#{value}.map { |__crsql_element| __crsql_to_db(__crsql_element, Domain::IdConverter) }")
    end
  end

  it "generates real COPY with schema quoting, parameter reordering and guarded completion" do
    source = generated_source(request_with("[#{copy_request}]"))
    source.should contain(%(COPY \\"public\\".\\"users\\"))
    source.should contain("__crsql_copy_field(__crsql_io, __crsql_item.id)")
    source.should contain("__crsql_copy_field(__crsql_io, __crsql_item.name)")
    source.should contain("__crsql_writer.__crsql_finish")
    source.should match(/ensure\n\s+__crsql_writer\.close/)
    source.should contain("result.rows_affected")
  end

  it "rejects COPY forms whose semantics cannot be preserved by direct column import" do
    ["INSERT INTO users (id,name) VALUES ($2::bigint,$1)",
     "INSERT INTO users (id,name) VALUES ($2,upper($1))",
     "INSERT INTO users (id,name) VALUES ($2,$1), ($2,$1)",
     "INSERT INTO users (id,name) VALUES ($2,$1) ON CONFLICT DO NOTHING",
     "INSERT INTO users (id,id) VALUES ($2,$2)"].each do |text|
      expect_raises(CrSQL::Error, /copy.sql: query CopyUsers:/) { generated_source(request_with("[#{copy_request(text)}]")) }
    end
  end

  it "requires result columns on batch row queries" do
    expect_raises(CrSQL::Error, /must have result columns/) do
      generated_source(request_with(%([{"name":"Batch","cmd":":batchmany","text":"SELECT 1"}])))
    end
  end

  it "supports parameterless batches without inventing a bound argument" do
    source = generated_source(request_with(%([{"name":"Count","cmd":":batchone","text":"SELECT 1","columns":[{"name":"total","type":{"name":"int4"},"not_null":true}]}])))
    source.should contain("struct CountParams")
    source.should contain("__crsql_executor.query_one(COUNT_SQL)")
  end

  it "escapes COPY schema and column identifiers instead of interpreting them as code" do
    query = JSON.parse(copy_request(%(INSERT INTO "odd""table" ("odd""column", id) VALUES ($1, $2))))
    query["insert_into_table"].as_h["name"] = JSON::Any.new("odd\"table")
    request = CrSQL::Protocol::Query.from_json(query.to_json)
    plan = CrSQL::SQL.copy_plan(request, "public")
    plan.statement.should eq(%(COPY "public"."odd""table" ("odd""column", "id") FROM STDIN))
    plan.parameters.should eq([1, 2])
  end
end

describe CrSQL::SQL do
  it "recognizes parameters outside strings, quoted names, dollar quotes and nested comments" do
    sql = %q(SELECT '$1', E'quote\' $2', "$3", $$ $4 $$, $tag$ $5 $tag$, $中文$ $12 $中文$, name$6, $7 /* x /* $8 */ */ -- $9
      , $10, '世界', $11)
    CrSQL::SQL.tokens(sql).compact_map(&.parameter).should eq([7, 10, 11])
  end

  it "preserves byte offsets after Unicode text" do
    sql = "SELECT '中文', $1"
    token = CrSQL::SQL.tokens(sql).last
    sql.byte_slice(token.offset, token.size).should eq("$1")
  end

  it "anchors matches at each byte offset and preserves Unicode token boundaries" do
    sql = "SELECT 中文٢, λ$3, $中文$hidden $9$中文$, 😀, +$1"
    tokens = CrSQL::SQL.tokens(sql)
    tokens.map(&.text).should eq(["SELECT", "中文٢", ",", "λ$3", ",", "$中文$hidden $9$中文$", ",", "😀", ",", "+", "$1"])
    tokens.compact_map(&.parameter).should eq([1])
    tokens.each do |token|
      token.text.valid_encoding?.should be_true
      sql.byte_slice(token.offset, token.size).should eq(token.text)
    end
  end

  it "keeps dialect quoting and comments opaque after multibyte identifiers" do
    sql = "SELECT 中文, `a?`, '世界?', ? /* ? */ -- ?\n, ?"
    { {true, false}, {false, true} }.each do |(mysql, sqlite)|
      tokens = CrSQL::SQL.tokens(sql, mysql: mysql, sqlite: sqlite)
      tokens.count { |token| token.text == "?" }.should eq(2)
      tokens.each { |token| sql.byte_slice(token.offset, token.size).should eq(token.text) }
    end
  end

  it "rejects invalid encoding before matching even inside skipped text" do
    ["SELECT ", "SELECT '", "-- "].each do |prefix|
      sql = prefix + String.new(Bytes[0xff])
      expect_raises(CrSQL::Error, "Invalid SQL encoding") { CrSQL::SQL.tokens(sql) }
    end
  end

  it "rejects unfinished quotes and comments" do
    ["SELECT 'unterminated", "SELECT $$unterminated", "/* unterminated"].each do |sql|
      expect_raises(CrSQL::Error) { CrSQL::SQL.tokens(sql) }
    end
  end
end
