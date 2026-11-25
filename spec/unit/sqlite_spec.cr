require "../spec_helper"

describe "SQLite generation" do
  it "uses the SQLite driver and excludes other database runtime helpers" do
    source = generated_source(request_with("[]", engine: "sqlite"))
    source.should contain(%(require "sqlite3"))
    source.should_not contain(%(require "pg"))
    source.should_not contain(%(require "mysql"))
    source.should_not contain("pg_catalog")
    source.should_not contain("__crsql_mysql_bytes")
    source.should contain("__crsql_with_control")
  end

  it "uses SQLite integer widths, floats and driver-supported conversions" do
    mapper = CrSQL::TypeMapper.new(engine: "sqlite")
    {"smallint" => "Int64", "integer" => "Int64", "bigint" => "Int64",
     "float" => "Float64", "real" => "Float64", "text" => "String",
     "blob" => "Bytes", "boolean" => "Bool", "date" => "String", "datetime" => "Time"}.each do |db_type, type|
      column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{db_type.to_json}}}))
      mapper.map(column).should eq("#{type}?")
    end
  end

  it "rejects ambiguous numeric declarations, unknown types and arrays" do
    mapper = CrSQL::TypeMapper.new(engine: "sqlite")
    %w(numeric decimal money any).each do |type|
      column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{type.to_json}}}))
      expect_raises(CrSQL::Error, /Unsupported SQLite/) { mapper.map(column) }
    end
    column = CrSQL::Protocol::Column.from_json(%({"type":{"name":"integer"},"is_array":true}))
    expect_raises(CrSQL::Error, /SQLite arrays/) { mapper.map(column) }
  end

  it "keeps SQLite identifier quotes and literals out of placeholder parsing" do
    sql = <<-'SQL'
      SELECT [a?], `?`, "?", 'it''s ?', '?' --?
      FROM a WHERE x = ?1 AND y = /*SLICE:ids*/?;
      SQL
    CrSQL::SQL.tokens(sql, sqlite: true).select(&.text.starts_with?('?')).map(&.text).should eq(["?1", "?"])
  end

  it "ignores SQLite slice marker text inside other comments" do
    query = CrSQL::Protocol::Query.from_json(<<-JSON)
      {"name":"ListItems","cmd":":many","text":"","params":[
        {"number":1,"column":{"name":"ids","type":{"name":"integer"},"is_sqlc_slice":true}},
        {"number":2,"column":{"name":"min_id","type":{"name":"integer"}}}
      ]}
      JSON
    [
      "/*SLICE:ids*/ ? AND id > -- /*SLICE:ids*/\n?",
      "/*SLICE:ids*/ ? AND id > /* ordinary comment /*SLICE:ids*/ ?",
      "/*SLICE:ids*/ ? AND id > /*SLICE:ids*/ -- ordinary comment\n?",
    ].each do |sql|
      bindings = CrSQL::SQL.positional_bindings(sql, query.params, sqlite: true)
      bindings.map(&.parameter_index).should eq([0, 1])
    end
  end

  it "supports explicit storage overrides for ambiguous declarations" do
    options = CrSQL::Protocol::Options.from_json(%({"overrides":[{"db_type":"numeric","crystal_type":"String","db_read_type":"String"}]}))
    mapper = CrSQL::TypeMapper.new(options, engine: "sqlite")
    mapper.map(CrSQL::Protocol::Column.from_json(%({"type":{"name":"numeric"}}))).should eq("String?")
  end

  it "rejects PostgreSQL COPY for SQLite" do
    expect_raises(CrSQL::Error, /only supported with PostgreSQL/) do
      generated_source(request_with(%([{"name":"Copy","cmd":":copyfrom","text":"INSERT INTO a VALUES (?)"}]), engine: "sqlite"))
    end
  end
end

describe "SQLite time precision configuration" do
  it "keeps default driver behavior and supports explicitly selected nanosecond storage" do
    column = CrSQL::Protocol::Column.from_json(%({"type":{"name":"datetime"}}))
    CrSQL::TypeMapper.new(engine: "sqlite").raw_type(column).should eq("Time")
    options = CrSQL::Protocol::Options.from_json(%({"sqlite_time_precision":"nanoseconds"}))
    mapper = CrSQL::TypeMapper.new(options, engine: "sqlite")
    mapper.map(column).should eq("Time?")
    mapper.raw_type(column).should eq("String")
    expect_raises(CrSQL::Error, /only supported with SQLite/) { CrSQL::TypeMapper.new(options, engine: "mysql") }
    options = CrSQL::Protocol::Options.from_json(%({"sqlite_time_precision":"unknown"}))
    expect_raises(CrSQL::Error, /sqlite_time_precision/) { CrSQL::TypeMapper.new(options, engine: "sqlite") }
  end
end

describe "SQLite calendar precision normalization" do
  it "applies the same nullable precision policy to all declaration casings" do
    %w(milliseconds nanoseconds).each do |precision|
      options = CrSQL::Protocol::Options.from_json(%({"sqlite_time_precision":#{precision.to_json}}))
      mapper = CrSQL::TypeMapper.new(options, engine: "sqlite")
      %w(datetime DATETIME DateTime timestamp TIMESTAMP TimeStamp).each do |type|
        {true, false}.each do |required|
          column = CrSQL::Protocol::Column.from_json(%({"type":{"name":#{type.to_json}},"not_null":#{required}}))
          mapper.map(column).should eq(required ? "Time" : "Time?")
          mapper.raw_type(column).should eq(precision == "nanoseconds" ? "String" : "Time")
        end
      end
    end
  end
end
