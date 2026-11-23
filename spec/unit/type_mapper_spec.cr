require "../spec_helper"

private def column(type, nullable = false, array = false, dims = 0)
  CrSQL::Protocol::Column.from_json({name: "value", type: {name: type}, not_null: !nullable, is_array: array, array_dims: dims}.to_json)
end

describe CrSQL::TypeMapper do
  mapper = CrSQL::TypeMapper.new

  it "accepts sqlc's qualified PostgreSQL builtin type names" do
    mapper.map(column("pg_catalog.int8")).should eq("Int64")
    mapper.map(column("pg_catalog.varchar", true)).should eq("String?")
  end

  it "keeps numeric precision and database-specific intervals" do
    mapper.map(column("numeric")).should eq("PG::Numeric")
    mapper.map(column("interval", true)).should eq("PG::Interval?")
  end

  it "models array and element nullability separately" do
    mapper.map(column("int4", false, true, 1)).should eq("Array(Int32?)")
    mapper.map(column("int4", true, true, 1)).should eq("Array(Int32?)?")
  end

  it "models declared array dimensions with nullable leaves and checks PostgreSQL's limit" do
    mapper.map(column("int4", false, true, 2)).should eq("Array(Array(Int32?))")
    mapper.map(column("uuid", true, true, 3)).should eq("Array(Array(Array(UUID?)))?")
    expect_raises(CrSQL::Error, /six dimensions/) { mapper.map(column("int4", false, true, 7)) }
  end

  it "serializes structured document parameters for the driver" do
    mapper.bind(column("jsonb"), "payload").should eq("payload.to_json")
    mapper.bind(column("json", true), "payload").should eq("payload.try(&.to_json)")
    mapper.bind(column("text"), "value").should eq("value")
  end
end
