require "../spec_helper"

describe CrSQL::Naming do
  it "renames fields and parameter names while escaping Crystal reserved methods" do
    names = CrSQL::Naming.new({"name" => "display_name", "id" => "class"})
    names.fields(["id", "name", "bio"], "column").should eq(["class_", "display_name", "bio"])
  end

  it "renames generated constants by their default snake-case names" do
    names = CrSQL::Naming.new({"authors_row" => "Writer", "create_author_params" => "WriterInput"})
    names.type("AuthorsRow").should eq("Writer")
    names.type("CreateAuthorParams").should eq("WriterInput")
    names.type("GetAuthorRow").should eq("GetAuthorRow")
  end

  it "rejects explicit field collisions while preserving duplicate self-join suffixes" do
    names = CrSQL::Naming.new({"name" => "title", "authors" => "writer"})
    expect_raises(CrSQL::Error, /conflicts between/) { names.fields(["name", "title"], "column") }
    names.fields(["authors", "authors"], "column").should eq(["writer", "writer_2"])
    names.fields(["user-id", "user_id"], "column").should eq(["user_id", "user_id_2"])
  end

  it "rejects code fragments, constant paths and empty targets" do
    ["", "Domain::Writer", "not-valid", "name;raise", "x\#{code}"].each do |value|
      expect_raises(CrSQL::Error, /Invalid rename/) { CrSQL::Naming.new({"name" => value}) }
    end
  end

  it "rejects model names that shadow common and engine-specific runtime types" do
    {"postgresql" => {"int4", "TimeOfDay"}, "sqlite" => {"integer", "CancellationToken"}, "mysql" => {"int", "MySql"}}.each do |engine, (type, reserved)|
      queries = [{name: "ReadValue", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: type}}]}]
      options = {rename: {read_value_row: reserved}}.to_json
      expect_raises(CrSQL::Error, "Generated model #{reserved} conflicts with a builtin or generated helper") do
        generated_source(request_with(queries.to_json, options, engine))
      end
    end
    query = %([{"name":"ReadValue","cmd":":one","text":"SELECT 1","columns":[{"name":"value","type":{"name":"int4"}}]}])
    source = generated_source(request_with(query, %({"rename":{"read_value_row":"CancellationToken"}})))
    source.should contain("struct CancellationToken")
  end

  it "rejects a parameter record that shadows a helper required by a later query" do
    queries = [
      {name: "Write", cmd: ":exec", text: "INSERT INTO records VALUES (?)", params: [{number: 1, column: {name: "id", type: {name: "int"}}}]},
      {name: "Read", cmd: ":one", text: "SELECT amount FROM records", columns: [{name: "amount", type: {name: "decimal"}}]},
    ]
    options = {emit_params_struct: true, rename: {write_params: "MySQLDecimalConverter"}}.to_json
    expect_raises(CrSQL::Error, "Generated model MySQLDecimalConverter conflicts with a builtin or generated helper") do
      generated_source(request_with(queries.to_json, options, "mysql"))
    end
    source = generated_source(request_with(queries.first(1).to_json, options, "mysql"))
    source.should contain("struct MySQLDecimalConverter")
  end

  it "rejects a result type that shadows the timeout constructor's exception" do
    {"postgresql" => "int4", "sqlite" => "integer", "mysql" => "int"}.each do |engine, type|
      queries = [{name: "ReadValue", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: type}}]}]
      expect_raises(CrSQL::Error, "Generated model ArgumentError conflicts with a builtin or generated helper") do
        generated_source(request_with(queries.to_json, %({"rename":{"read_value_row":"ArgumentError"}}), engine))
      end
    end
  end

  it "only reserves Enumerable when a batch or bulk import requires it" do
    query = {name: "ReadValue", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: "int4"}}]}
    options = %({"rename":{"read_value_row":"Enumerable"}})
    generated_source(request_with([query].to_json, options)).should contain("struct Enumerable")
    batch = query.merge({name: "BatchReadValue", cmd: ":batchone"})
    copy = {name: "CopyValues", cmd: ":copyfrom", text: "INSERT INTO records (id) VALUES ($1)",
            insert_into_table: {name: "records"}, params: [{number: 1, column: {name: "id", type: {name: "int4"}}}]}
    [[query, batch].to_json, [query, copy].to_json].each do |queries|
      expect_raises(CrSQL::Error, "Generated model Enumerable conflicts with a builtin or generated helper") do
        generated_source(request_with(queries, options))
      end
    end
  end

  it "reserves the stream type when PostgreSQL time or array decoders are emitted" do
    query = {name: "ReadValue", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: "int4"}}]}
    options = %({"rename":{"read_value_row":"IO"}})
    generated_source(request_with([query].to_json, options)).should contain("struct IO")
    time = {name: "ReadTime", cmd: ":one", text: "SELECT value", columns: [{name: "value", type: {name: "time"}}]}
    array = {name: "ReadArray", cmd: ":one", text: "SELECT value", columns: [{name: "value", type: {name: "int4"}, is_array: true}]}
    [[query, time].to_json, [query, array].to_json].each do |queries|
      expect_raises(CrSQL::Error, "Generated model IO conflicts with a builtin or generated helper") do
        generated_source(request_with(queries, options))
      end
    end
  end

  it "detects collisions between renamed result types across queries" do
    queries = [{name: "First", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: "int4"}}]},
               {name: "Second", cmd: ":one", text: "SELECT 2", columns: [{name: "value", type: {name: "int4"}}]}]
    expect_raises(CrSQL::Error, /result type Same is duplicated/) do
      generated_source(request_with(queries.to_json, {rename: {first_row: "Same", second_row: "Same"}}.to_json))
    end
  end

  it "does not retain model declarations between generations" do
    request = request_with(%([{"name":"Get","cmd":":one","text":"SELECT 1","columns":[{"name":"value","type":{"name":"int4"}}]}]), %({"rename":{"get_row":"Value"}}))
    generator = CrSQL::Generator.new(CrSQL::Protocol::Request.from_json(request))
    generator.generate.should eq(generator.generate)
  end
end
