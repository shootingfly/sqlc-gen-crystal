require "../spec_helper"

private def params_queries
  %w(one many exec execrows execresult).map do |command|
    {
      name: "Read#{command.camelcase}", cmd: ":#{command}", text: "SELECT $1", filename: "records.sql",
      comments: ["查询说明。", "First line\rsecond line\n\#{not_executed}"],
      params: [{number: 1, column: {name: "params", type: {name: "text"}, not_null: false}}],
      columns: %w(one many).includes?(command) ? [{name: "value", type: {name: "text"}}] : [] of NamedTuple(name: String, type: NamedTuple(name: String)),
    }
  end
end

describe "parameter records and query documentation" do
  it "keeps ordinary parameter records opt-in and omits records for queries without parameters" do
    source = generated_source(request_with(params_queries.to_json))
    source.should_not contain("struct ReadOneParams")
    source.should contain("def read_one(*, params : String?)")
    source = generated_source(request_with(%([{"name":"List","cmd":":many","text":"SELECT 1","columns":[{"name":"id","type":{"name":"int4"}}]}]), %({"emit_params_struct":true})))
    source.should_not contain("ListParams")
    source.should contain("def list(&)")
  end

  it "adds delegating overloads for every ordinary annotation without duplicating execution" do
    source = generated_source(request_with(params_queries.to_json, %({"emit_params_struct":true})))
    source.should contain("getter params : String?")
    source.should contain("def read_one(params : ReadOneParams) : ReadOneRow")
    source.should contain("def read_one?(params : ReadOneParams) : ReadOneRow?")
    source.should contain("self.read_one?(params: params.params)")
    source.should contain("def read_many(params : ReadManyParams) : Array(ReadManyRow)")
    source.should contain("def read_many(params : ReadManyParams, &) : Nil")
    source.should contain("self.read_many(params: params.params) do |row|")
    source.should contain("def read_exec(params : ReadExecParams) : Nil")
    source.should contain("def read_execrows(params : ReadExecrowsParams) : Int64")
    source.should contain("def read_execresult(params : ReadExecresultParams) : DB::ExecResult")
  end

  it "applies type and field renames to ordinary parameter records" do
    source = generated_source(request_with(params_queries.to_json, %({"emit_params_struct":true,"rename":{"read_one_params":"Input","params":"input_value"}})))
    source.should contain("struct Input")
    source.should contain("getter input_value : String?")
    source.should contain("def read_one(params : Input)")
    source.should contain("self.read_one(input_value: params.input_value)")
  end

  it "rejects parameter records that collide with result, parameter or enum types" do
    [
      %({"emit_params_struct":true,"rename":{"read_one_params":"ReadManyRow"}}),
      %({"emit_params_struct":true,"rename":{"read_one_params":"Input","read_many_params":"Input"}}),
    ].each do |options|
      expect_raises(CrSQL::Error, /conflicts|duplicated/) { generated_source(request_with(params_queries.to_json, options)) }
    end
    input = JSON.parse(request_with(params_queries.to_json, %({"emit_params_struct":true})))
    input.as_h["catalog"] = JSON.parse(%({"schemas":[{"name":"public","enums":[{"name":"read_one_params","vals":["first"]}]}]}))
    input["queries"][0]["columns"][0]["type"].as_h["name"] = JSON::Any.new("read_one_params")
    expect_raises(CrSQL::Error, /conflicting Crystal constant ReadOneParams/) { generated_source(input.to_json) }
  end

  it "preserves descriptions and source filenames on each overload as safe comments" do
    source = generated_source(request_with(params_queries.to_json, %({"emit_params_struct":true})))
    source.scan("# 查询说明。").size.should eq(14)
    source.scan(%(# Source: "records.sql")).size.should eq(14)
    source.should contain("# First line\n    # second line\n    # \#{not_executed}")
    source.should_not contain("# ```sql")
    query = {name: "Danger", cmd: ":exec", text: "SELECT 1", filename: "file\nraise \"injected\".sql"}
    generated_source(request_with([query].to_json)).should contain(%(# Source: "file\\nraise \\"injected\\".sql"))
  end

  it "optionally documents the analyzed statement including multiline text" do
    source = generated_source(request_with(params_queries.to_json, %({"emit_sql_as_comment":true})))
    source.should contain("# ```sql\n    # SELECT $1\n    # ```\n    def read_one")
    source.scan("# ```sql").size.should eq(7)
  end

  it "preserves documentation on batch and import variants without requiring ordinary records" do
    queries = %w(batchone batchmany batchexec copyfrom).map do |command|
      {
        name: "Write#{command.camelcase}", cmd: ":#{command}", filename: "batch.sql", comments: ["Batch description"],
        text: "INSERT INTO authors (name) VALUES ($1)", insert_into_table: {name: "authors"},
        params: [{number: 1, column: {name: "name", type: {name: "text"}, not_null: true}}],
        columns: %w(batchone batchmany).includes?(command) ? [{name: "name", type: {name: "text"}}] : [] of NamedTuple(name: String, type: NamedTuple(name: String)),
      }
    end
    source = generated_source(request_with(queries.to_json))
    source.scan("# Batch description").size.should eq(9)
    source.scan(%(# Source: "batch.sql")).size.should eq(9)
    source.should contain("struct WriteCopyfromParams")
  end
end
