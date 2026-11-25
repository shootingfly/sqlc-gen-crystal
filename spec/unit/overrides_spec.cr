require "../spec_helper"

private def override_mapper(rules, catalog = nil)
  options = CrSQL::Protocol::Options.from_json(%({"overrides":#{rules}}))
  CrSQL::TypeMapper.new(options, catalog)
end

private def override_column(type = "int8", *, nullable = false, array = false, name = "id", original_name = "", table = "users")
  CrSQL::Protocol::Column.from_json({name: name, original_name: original_name, type: {name: type}, not_null: !nullable,
                                     is_array: array, table: {schema: "public", name: table}}.to_json)
end

describe "type overrides" do
  it "prefers physical-column overrides over type overrides even through aliases" do
    mapper = override_mapper(<<-JSON)
      [{"db_type":"bigint","crystal_type":"Domain::Id","converter":"Domain::IdConverter"},
       {"column":"public.users.id","crystal_type":"Domain::UserId","converter":"Domain::UserIdConverter"}]
      JSON
    field = override_column(name: "alias", original_name: "id")
    mapper.map(field).should eq("Domain::UserId")
    mapper.read(field, "rs").should eq("Domain::UserIdConverter.from_db(rs.read(Int64))")
    mapper.bind(field, "value").should eq("Domain::UserIdConverter.to_db(value)")
    mapper.map(override_column(table: "books")).should eq("Domain::Id")
  end

  it "matches qualified aliases, separates nullability and applies SQL nullability automatically" do
    mapper = override_mapper(<<-JSON)
      [{"db_type":"bigint","nullable":false,"crystal_type":"Domain::Id","converter":"Domain::IdConverter"},
       {"db_type":"pg_catalog.int8","nullable":true,"crystal_type":"Domain::OptionalId","converter":"Domain::OptionalIdConverter"}]
      JSON
    mapper.map(override_column("pg_catalog.int8")).should eq("Domain::Id")
    field = override_column(nullable: true)
    mapper.map(field).should eq("Domain::OptionalId?")
    mapper.read(field, "rs").should contain("rs.read(Int64?)")
  end

  it "treats array overrides as whole values and leaves scalar rules separate" do
    mapper = override_mapper(<<-JSON)
      [{"db_type":"int4","array":true,"crystal_type":"Domain::Numbers","converter":"Domain::NumbersConverter"}]
      JSON
    field = override_column("int4", array: true, nullable: true)
    mapper.map(field).should eq("Domain::Numbers?")
    mapper.read(field, "rs").should eq("__crsql_from_db(__crsql_array(rs.as(PG::ResultSet).__crsql_read_array, Array(Int32?), 1, rs.statement.connection.as(PG::Connection)), Domain::NumbersConverter)")
    mapper.map(override_column("int4")).should eq("Int32")
  end

  it "keeps column priority separate from nullability and array selection in every rule order" do
    rules = [
      {db_type: "int8", crystal_type: "Domain::Number", converter: "Domain::NumberConverter"},
      {column: "*.*.*", crystal_type: "Domain::Value", converter: "Domain::ValueConverter"},
      {column: "users.*", crystal_type: "Domain::UserValue", converter: "Domain::UserValueConverter"},
      {column: "users.id", nullable: false, crystal_type: "Domain::Id", converter: "Domain::IdConverter"},
      {column: "users.id", nullable: true, array: true, crystal_type: "Domain::Ids", converter: "Domain::IdsConverter"},
    ]
    rules.size.times do |offset|
      mapper = override_mapper(rules.rotate(offset).to_json)
      mapper.map(override_column).should eq("Domain::Id")
      field = override_column(nullable: true)
      mapper.map(field).should eq("Domain::UserValue?")
      mapper.read(field, "rs").should eq("__crsql_from_db(rs.read(Int64?), Domain::UserValueConverter)")
      mapper.bind(field, "value").should eq("__crsql_to_db(value, Domain::UserValueConverter)")
      mapper.map(override_column(array: true, nullable: true)).should eq("Domain::Ids?")
      mapper.map(override_column(array: true)).should eq("Array(Int64?)")
      mapper.map(CrSQL::Protocol::Column.from_json(%({"type":{"name":"int8"},"not_null":true}))).should eq("Domain::Number")
    end
  end

  it "normalizes column selectors and embedded table context against a non-public default schema" do
    catalog = CrSQL::Protocol::Catalog.from_json(%({"default_schema":"tenant"}))
    mapper = override_mapper(%([{"column":"users.id","crystal_type":"Domain::Id","converter":"Domain::IdConverter"}]), catalog)
    field = CrSQL::Protocol::Column.from_json(%({"name":"alias","original_name":"id","type":{"name":"int8"},"not_null":true}))
    mapper.map(field).should eq("Int64")
    mapper.map(field, CrSQL::Protocol::Identifier.new("users")).should eq("Domain::Id")
    mapper.map(field, CrSQL::Protocol::Identifier.new("users", "other")).should eq("Int64")
    mapper.raw_read(field, "rs", CrSQL::Protocol::Identifier.new("users")).should eq("rs.read(Int64)")
    mapper.decode(field, "value", CrSQL::Protocol::Identifier.new("users")).should eq("Domain::IdConverter.from_db(value)")
  end

  it "keeps engine-specific type names and unsigned values in override lookup" do
    { {"mysql", "bigint", "UInt64"}, {"sqlite", "integer", "Int64"} }.each do |(engine, name, read_type)|
      options = CrSQL::Protocol::Options.from_json({overrides: [
        {db_type: name.upcase, nullable: false, crystal_type: "Domain::Id", converter: "Domain::IdConverter"},
        {db_type: name, nullable: true, crystal_type: "Domain::OptionalId", converter: "Domain::OptionalIdConverter"},
      ]}.to_json)
      mapper = CrSQL::TypeMapper.new(options, engine: engine)
      field = CrSQL::Protocol::Column.from_json({type: {name: name}, not_null: true, unsigned: true}.to_json)
      mapper.map(field).should eq("Domain::Id")
      mapper.read(field, "rs").should eq("Domain::IdConverter.from_db(rs.read(#{read_type}))")
      field.not_null = false
      mapper.map(field).should eq("Domain::OptionalId?")
      mapper.bind(field, "value").should eq("__crsql_to_db(value, Domain::OptionalIdConverter)")
    end
  end

  it "supports unknown database types with an explicit driver read type" do
    mapper = override_mapper(<<-JSON)
      [{"db_type":"public.email","crystal_type":"Domain::Email","db_read_type":"String","converter":"Domain::EmailConverter"}]
      JSON
    field = override_column("public.email", nullable: true)
    mapper.map(field).should eq("Domain::Email?")
    mapper.read(field, "rs").should eq("__crsql_from_db(rs.read(String?), Domain::EmailConverter)")
  end

  it "requires conversion rather than silently changing a driver read type" do
    mapper = override_mapper(%([{"db_type":"int8","crystal_type":"String"}]))
    expect_raises(CrSQL::Error, /needs a converter/) { mapper.map(override_column) }
    mapper = override_mapper(%([{"db_type":"int8","crystal_type":"Int64"}]))
    mapper.map(override_column).should eq("Int64")
  end

  it "rejects ambiguous selectors including qualified and unqualified equivalents" do
    rules = %([{"db_type":"bigint","crystal_type":"Int64"},{"db_type":"pg_catalog.int8","nullable":true,"crystal_type":"Int64"}])
    expect_raises(CrSQL::Error, /Ambiguous overrides/) { override_mapper(rules) }
    rules = %([{"column":"users.id","crystal_type":"Int64"},{"column":"public.users.id","crystal_type":"Int64"}])
    expect_raises(CrSQL::Error, /Ambiguous overrides/) { override_mapper(rules) }
  end

  it "rejects malformed configuration instead of emitting executable expressions" do
    [
      %([{"crystal_type":"String"}]),
      %([{"db_type":"text","column":"users.id","crystal_type":"String"}]),
      %([{"column":"id","crystal_type":"String"}]),
      %([{"db_type":"text","crystal_type":"String;exit"}]),
      "[{\"db_type\":\"text\",\"crystal_type\":\"Array(\"}]",
      %([{"db_type":"text","crystal_type":"String?"}]),
      %([{"db_type":"text","crystal_type":"String? "}]),
      %([{"db_type":"text","crystal_type":"String","converter":"Codec.new"}]),
    ].each do |rules|
      expect_raises(CrSQL::Error) { override_mapper(rules) }
    end
  end

  it "handles a qualified type name even when the protocol also supplies its schema" do
    catalog = CrSQL::Protocol::Catalog.from_json(%({"schemas":[{"name":"audit","enums":[{"name":"status","vals":["ok"]}]}]}))
    mapper = override_mapper("[]", catalog)
    field = CrSQL::Protocol::Column.from_json(%({"type":{"schema":"audit","name":"audit.status"},"not_null":true}))
    mapper.map(field).should eq("AuditStatus")
  end

  it "allows namespaced generic types but delegates actual type checking to Crystal" do
    mapper = override_mapper(%([{"db_type":"text","crystal_type":"::Domain::Box(String?)","converter":"::Domain::BoxConverter"}]))
    mapper.map(override_column("text")).should eq("::Domain::Box(String?)")
  end
end
