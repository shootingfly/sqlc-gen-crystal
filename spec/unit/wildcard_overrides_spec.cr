require "../spec_helper"

private def wildcard_column(table = "users", name = "id", schema = "public", *, nullable = false, array = false)
  CrSQL::Protocol::Column.from_json({name: "alias", original_name: name, table: {name: table, schema: schema},
                                     type: {name: "int8"}, not_null: !nullable, is_array: array}.to_json)
end

private def wildcard_mapper(rules)
  CrSQL::TypeMapper.new(CrSQL::Protocol::Options.from_json({overrides: JSON.parse(rules)}.to_json))
end

describe "wildcard type overrides" do
  it "prefers exact columns over narrow wildcards, broad wildcards and database types regardless of order" do
    rules = [
      {column: "users.id", crystal_type: "Domain::UserId", converter: "Domain::UserIdConverter"},
      {column: "*.id", crystal_type: "Domain::PublicId", converter: "Domain::PublicIdConverter"},
      {column: "*.*.id", crystal_type: "Domain::Id", converter: "Domain::IdConverter"},
      {db_type: "int8", crystal_type: "Domain::Number", converter: "Domain::NumberConverter"},
    ]
    [rules, rules.reverse].each do |order|
      mapper = wildcard_mapper(order.to_json)
      mapper.map(wildcard_column).should eq("Domain::UserId")
      mapper.map(wildcard_column("books")).should eq("Domain::PublicId")
      mapper.map(wildcard_column("users", schema: "audit")).should eq("Domain::Id")
      mapper.map(wildcard_column(name: "other")).should eq("Domain::Number")
    end
  end

  it "supports a wildcard column component, nullability and whole-array rules" do
    rules = %([{"column":"users.*","crystal_type":"Domain::Numbers","converter":"Domain::NumbersConverter","array":true,"nullable":true}])
    mapper = wildcard_mapper(rules)
    mapper.map(wildcard_column(name: "values", nullable: true, array: true)).should eq("Domain::Numbers?")
    mapper.map(wildcard_column(name: "values", array: true)).should eq("Array(Int64?)")
    mapper.map(wildcard_column).should eq("Int64")
  end

  it "rejects equally specific overlapping patterns even if no current query uses them" do
    rules = %([{"column":"public.*.id","crystal_type":"Int64"},{"column":"*.users.id","crystal_type":"Int64"}])
    expect_raises(CrSQL::Error, /Ambiguous overrides/) { wildcard_mapper(rules) }
  end

  it "allows disjoint equally specific patterns and nullable variants" do
    rules = %([{"column":"public.*.id","crystal_type":"Int64","nullable":true},{"column":"public.*.id","crystal_type":"Int64","nullable":false},{"column":"audit.*.id","crystal_type":"Int64"}])
    wildcard_mapper(rules).map(wildcard_column).should eq("Int64")
  end

  it "requires whole-component wildcards and leaves columns without provenance on their default mapping" do
    ["user*.id", "public.users.i*", "*", "a.b.c.d"].each do |selector|
      expect_raises(CrSQL::Error, /Invalid override selector/) do
        wildcard_mapper([{column: selector, crystal_type: "Int64"}].to_json)
      end
    end
    mapper = wildcard_mapper(%([{"column":"*.*.*","crystal_type":"Domain::Id","converter":"Domain::IdConverter"}]))
    field = CrSQL::Protocol::Column.from_json(%({"name":"id","type":{"name":"int8"},"not_null":true}))
    mapper.map(field).should eq("Int64")
  end
end
