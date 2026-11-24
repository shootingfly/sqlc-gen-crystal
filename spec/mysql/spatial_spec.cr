require "./spec_helper"
require "../../examples/mysql/generated/spatial/queries"

describe "MySQL explicit spatial overrides" do
  it "round trips geometry kinds, reference systems and nullable values without changing bytes" do
    with_mysql do |_, tx|
      connection = tx.connection
      connection.exec("CREATE TEMPORARY TABLE spatial_values (id BIGINT PRIMARY KEY, shape GEOMETRY NOT NULL, optional_shape GEOMETRY)")
      begin
        queries = Example::MySQLSpatialStore::Queries.new(tx)
        {"POINT(10 20)", "LINESTRING(0 0,1 2)", "POLYGON((0 0,0 1,1 1,0 0))", "MULTIPOINT((0 0),(1 2))", "GEOMETRYCOLLECTION(POINT(1 2))"}.each_with_index do |text, index|
          raw = connection.query_one("SELECT ST_GeomFromText(?)", text, as: Bytes)
          shape = MySql::GeometryValue.from_db(raw)
          id = index.to_i64 + 1
          queries.insert_spatial_value(id: id, shape: shape, optional_shape: nil)
          row = queries.get_spatial_value(id: id)
          row.shape.bytes.should eq(raw)
          row.shape.srid.should eq(0)
          row.optional_shape.should be_nil
          queries.set_optional_shape(id: id, shape: shape).should eq(1)
          queries.get_spatial_value(id: id).optional_shape.not_nil!.wkb.should eq(shape.wkb)
        end
        raw = connection.query_one("SELECT ST_GeomFromText('POINT(10 20)', 4326)", as: Bytes)
        shape = MySql::GeometryValue.from_db(raw)
        shape.srid.should eq(4326)
        MySql::GeometryValue.from_wkb(shape.wkb, 4326_u32).bytes.should eq(raw)
        queries.insert_spatial_value(Example::MySQLSpatialStore::InsertSpatialValueParams.new(99_i64, shape, shape))
        queries.get_spatial_value(id: 99_i64).shape.bytes.should eq(raw)
        connection.unprepared.query_one("SELECT shape FROM spatial_values WHERE id = 99", as: Bytes).should eq(raw)
        queries.set_optional_shape(id: 99_i64, shape: nil)
        queries.get_spatial_value(id: 99_i64).optional_shape.should be_nil
        queries.transaction do |nested|
          nested.insert_spatial_value(id: 100_i64, shape: shape, optional_shape: nil)
          raise DB::Rollback.new
        end
        queries.get_spatial_value?(id: 100_i64).should be_nil
      ensure
        connection.exec("DROP TEMPORARY TABLE spatial_values")
      end
    end
  end

  it "rejects malformed container headers before binding" do
    expect_raises(ArgumentError) { MySql::GeometryValue.from_db(Bytes[0]) }
    expect_raises(ArgumentError) { MySql::GeometryValue.from_wkb(Bytes[2, 1, 0, 0, 0]) }
  end
end
