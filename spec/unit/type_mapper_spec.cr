require "../spec_helper"

private def column(type, nullable = false, array = false, dims = 0)
  SqlcGenCrystal::Protocol::Column.from_json({name: "value", type: {name: type}, not_null: !nullable, is_array: array, array_dims: dims}.to_json)
end

describe SqlcGenCrystal::TypeMapper do
  mapper = SqlcGenCrystal::TypeMapper.new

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

  it "rejects multidimensional arrays" do
    expect_raises(SqlcGenCrystal::Error, /Multidimensional/) { mapper.map(column("int4", false, true, 2)) }
  end

  it "serializes structured document parameters for the driver" do
    mapper.bind(column("jsonb"), "payload").should eq("payload.to_json")
    mapper.bind(column("json", true), "payload").should eq("payload.try(&.to_json)")
    mapper.bind(column("text"), "value").should eq("value")
  end
end
