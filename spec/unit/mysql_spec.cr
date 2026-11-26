require "../spec_helper"

describe "MySQL generation" do
  it "uses the MySQL driver without PostgreSQL runtime calls" do
    source = generated_source(request_with("[]", engine: "mysql"))
    source.should contain(%(require "mysql"))
    source.should_not contain(%(require "pg"))
    source.should_not contain("pg_catalog")
    source.should_not contain("PostgreSQL")
    source.should contain("max_execution_time")
    source.should_not contain("return yield @db")
  end

  it "maps binary protocol types and preserves nullable values" do
    mapper = CrSQL::TypeMapper.new(engine: "mysql")
    {"tinyint" => "Int8", "smallint" => "Int16", "mediumint" => "Int32", "int" => "Int32",
     "bigint" => "Int64", "float" => "Float32", "double" => "Float64", "var_string" => "String",
     "char" => "String", "varbinary" => "Bytes", "datetime" => "Time", "time" => "Time::Span"}.each do |db_type, type|
      column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{db_type.to_json}}}))
      mapper.map(column).should eq("#{type}?")
      mapper.raw_type(column).should eq(type)
    end
  end

  it "maps nullable and required decimals to exact values without floating-point conversion" do
    mapper = CrSQL::TypeMapper.new(engine: "mysql")
    %w(decimal numeric).each do |type|
      {false, true}.each do |not_null|
        column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{type.to_json}},"not_null":#{not_null}}))
        mapper.map(column).should eq(not_null ? "BigDecimal" : "BigDecimal?")
        mapper.raw_type(column).should eq("String")
        mapper.bind(column, "amount").should contain("MySql::DecimalValue.wrap")
      end
    end
  end

  it "keeps explicit floating-point overrides and permits exact text and custom converters" do
    column = CrSQL::Protocol::Column.from_json(%({"type":{"name":"decimal"}}))
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Float64"}]}))
    mapper = CrSQL::TypeMapper.new(options, engine: "mysql")
    mapper.map(column).should eq("Float64?")
    mapper.raw_type(column).should eq("Float64")
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Amount","converter":"AmountConverter"}]}))
    mapper = CrSQL::TypeMapper.new(options, engine: "mysql")
    mapper.map(column).should eq("Amount?")
    mapper.raw_type(column).should eq("String")
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"String"}]}))
    mapper = CrSQL::TypeMapper.new(options, engine: "mysql")
    mapper.map(column).should eq("String?")
    mapper.bind(column, "amount").should eq("MySql::DecimalValue.wrap(amount)")
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Bytes","db_read_type":"Bytes"}]}))
    expect_raises(CrSQL::Error, /String .*explicit Float64/) { CrSQL::TypeMapper.new(options, engine: "mysql").map(column) }
  end

  it "includes the standard decimal library only when exact numeric objects are generated" do
    source = generated_source(request_with(%([{"name":"Amount","cmd":":one","text":"SELECT amount FROM records","columns":[{"name":"amount","type":{"name":"decimal"},"not_null":true}]}]), engine: "mysql"))
    source.should contain(%(require "big"))
    source.should contain("getter amount : BigDecimal")
    source.should contain("MySQLDecimalConverter.from_db")
    generated_source(request_with("[]", engine: "mysql")).should_not contain(%(require "big"))
  end

  it "rejects types the MySQL driver cannot faithfully decode" do
    mapper = CrSQL::TypeMapper.new(engine: "mysql")
    %w(geometry).each do |type|
      column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{type.to_json}}}))
      expect_raises(CrSQL::Error, /Unsupported MySQL/) { mapper.map(column) }
    end
    column = CrSQL::Protocol::Column.from_json(%({"type":{"name":"bigint"},"unsigned":true}))
    mapper.map(column).should eq("UInt64?")
  end

  it "maps unsigned widths, JSON, bit values and years" do
    mapper = CrSQL::TypeMapper.new(engine: "mysql")
    {"tinyint" => "UInt8", "smallint" => "UInt16", "mediumint" => "UInt32", "int" => "UInt32", "bigint" => "UInt64"}.each do |name, expected|
      column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{name.to_json}},"unsigned":true}))
      mapper.map(column).should eq("#{expected}?")
    end
    {"json" => "JSON::Any", "bit" => "UInt64", "year" => "Int32"}.each do |name, expected|
      mapper.map(CrSQL::Protocol::Column.from_json(%({"type":{"name":#{name.to_json}}}))).should eq("#{expected}?")
    end
  end

  it "uses the same document mapping and converter regardless of MySQL type casing" do
    %w(json JSON Json).each do |name|
      mapper = CrSQL::TypeMapper.new(engine: "mysql")
      column = CrSQL::Protocol::Column.from_json({type: {name: name}}.to_json)
      result = mapper.result_read(column, "rs")
      result.type.should eq("JSON::Any?")
      result.raw.should eq("rs.read(String?)")
      result.decoded.should eq("__crsql_from_db(rs.read(String?), MySQLJSONConverter)")
      mapper.bind(column, "payload").should eq("__crsql_to_db(payload, MySQLJSONConverter)")
      mapper.uses_json.should be_true
    end
  end

  it "keeps MySQL catalog enums as strings, including set combinations" do
    catalog = CrSQL::Protocol::Catalog.from_json(%({"schemas":[{"name":"public","enums":[{"name":"records_tags","vals":["a","b"]}]}]}))
    mapper = CrSQL::TypeMapper.new(catalog: catalog, engine: "mysql")
    column = CrSQL::Protocol::Column.from_json(%({"type":{"schema":"public","name":"records_tags"},"not_null":true}))
    mapper.map(column).should eq("String")
    mapper.bind(column, "tags").should eq("tags")
    mapper.enums.used.should be_empty
  end

  it "tokenizes question marks only outside MySQL quotes and comments" do
    sql = <<-'SQL'
      SELECT `?`, '?', 'escaped\'? ', "?", ? # ?
      WHERE x IN (/*SLICE:ids*/?) -- ?
      SQL
    CrSQL::SQL.tokens(sql, mysql: true).count { |token| token.text == "?" }.should eq(2)
  end

  it "rejects PostgreSQL COPY for MySQL" do
    expect_raises(CrSQL::Error, /only supported with PostgreSQL/) do
      generated_source(request_with(%([{"name":"Copy","cmd":":copyfrom","text":"INSERT INTO x VALUES (?)"}]), engine: "mysql"))
    end
  end
end

describe "MySQL unsigned insert result selection" do
  it "generates complete unsigned results only for explicitly selected insert queries" do
    query = {name: "CreateValue", cmd: ":execlastid", text: "INSERT INTO records VALUES (1)", insert_into_table: {name: "records"}}
    options = %({"module":"Test::Store","mysql_unsigned_insert_ids":["CreateValue"]})
    source = generated_source(request_with([query].to_json, options, engine: "mysql"))
    source.should contain("def create_value() : UInt64")
    source.should contain("unsigned_insert_id: true")
    source.should contain("as(MySql::Connection).__crsql_exec_unsigned")
    generated_source(request_with([query].to_json, engine: "mysql")).should contain("def create_value() : Int64")
  end

  it "rejects unknown selectors, duplicates, other engines and result-producing queries" do
    options = %({"mysql_unsigned_insert_ids":["Missing"]})
    expect_raises(CrSQL::Error, /Unknown mysql_unsigned_insert_ids/) { generated_source(request_with("[]", options, engine: "mysql")) }
    expect_raises(CrSQL::Error, /only supported with MySQL/) { generated_source(request_with("[]", options, engine: "sqlite")) }
    options = %({"mysql_unsigned_insert_ids":["Missing","Missing"]})
    expect_raises(CrSQL::Error, /Duplicate/) { generated_source(request_with("[]", options, engine: "mysql")) }
    options = %({"mysql_unsigned_insert_ids":["ReadValue"]})
    query = {name: "ReadValue", cmd: ":one", text: "SELECT 1"}
    expect_raises(CrSQL::Error, /requires an INSERT execution query/) { generated_source(request_with([query].to_json, options, engine: "mysql")) }
  end
end
