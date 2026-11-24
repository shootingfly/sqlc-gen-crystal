require "../spec_helper"

describe "MySQL generation" do
  it "uses the MySQL driver without PostgreSQL runtime calls" do
    source = generated_source(request_with("[]", engine: "mysql"))
    source.should contain(%(require "mysql"))
    source.should_not contain(%(require "pg"))
    source.should_not contain("pg_catalog")
    source.should_not contain("PostgreSQL")
    source.should contain("statement_timeout is not supported with MySQL")
    source.should contain("yield @db")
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

  it "rejects implicit decimal precision loss for nullable and non-null columns" do
    mapper = CrSQL::TypeMapper.new(engine: "mysql")
    %w(decimal numeric).each do |type|
      {false, true}.each do |not_null|
        column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{type.to_json}},"not_null":#{not_null}}))
        expect_raises(CrSQL::Error, /explicit Float64 override/) { mapper.map(column) }
        expect_raises(CrSQL::Error, /explicit Float64 override/) { mapper.bind(column, "amount") }
      end
    end
  end

  it "requires explicit consent for floating-point decimal overrides and converters" do
    column = CrSQL::Protocol::Column.from_json(%({"type":{"name":"decimal"}}))
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Float64"}]}))
    CrSQL::TypeMapper.new(options, engine: "mysql").map(column).should eq("Float64?")
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Amount","converter":"AmountConverter","db_read_type":"Float64"}]}))
    CrSQL::TypeMapper.new(options, engine: "mysql").map(column).should eq("Amount?")
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"Amount","converter":"AmountConverter"}]}))
    expect_raises(CrSQL::Error, /explicitly configure Float64/) { CrSQL::TypeMapper.new(options, engine: "mysql").map(column) }
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"decimal","crystal_type":"String","db_read_type":"String"}]}))
    expect_raises(CrSQL::Error, /cast to CHAR/) { CrSQL::TypeMapper.new(options, engine: "mysql").map(column) }
  end

  it "reports the query source when a decimal result has no precision policy" do
    request = request_with(%([{"name":"Amount","filename":"amounts.sql","cmd":":one","text":"SELECT amount FROM records","columns":[{"name":"amount","type":{"name":"decimal"},"not_null":true}]}]), engine: "mysql")
    expect_raises(CrSQL::Error, /amounts.sql: query Amount: MySQL DECIMAL/) { CrSQL.generate(request) }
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
