require "spec"
require "../../examples/postgresql/generated/typed/queries"

alias Typed = Example::TypedStore

private def with_typed_store(&)
  DB.open(ENV["DATABASE_URL"]) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE typed_records RESTART IDENTITY")
      yield Typed::Queries.new(tx), tx.connection
      tx.rollback
    end
  end
end

private def typed_values
  {
    external_id: Example::ExternalId.new(42_i64), parent_id: Example::Identifier.new(7_i64),
    status: Typed::AuthorStatus::InProgress, optional_status: Typed::AuthorStatus::InProgress2,
    statuses: [Typed::AuthorStatus::Draft, nil, Typed::AuthorStatus::Null, Typed::AuthorStatus::Value, Typed::AuthorStatus::Value2, Typed::AuthorStatus::Nil],
    audit_status: Typed::AuditAuthorStatus::Enabled, raw_status: "draft",
    amount: Example::DecimalValue.new("12345678901234567890.123456789"), optional_amount: Example::DecimalValue.new("-0.000000001"),
    payload: Example::Document.new(JSON.parse(%({"hello":"世界"}))), numbers: Example::NumberList.new([1, nil, 3]),
    email: Example::Email.new("ada@example.com"),
  }
end

describe "enum and override query generation" do
  it "round trips scalar enums, exact labels, custom types and column overrides" do
    with_typed_store do |queries, connection|
      values = typed_values
      row = queries.create_typed_record(**values)
      row.should be_a(Typed::TypedRecordsRow)
      row.id.should be_a(Example::RecordId)
      row.external_id.should eq(values[:external_id])
      row.parent_id.should eq(values[:parent_id])
      row.status.should eq(Typed::AuthorStatus::InProgress)
      row.optional_status.should eq(Typed::AuthorStatus::InProgress2)
      row.audit_status.should eq(Typed::AuditAuthorStatus::Enabled)
      row.raw_status.should eq("draft")
      row.amount.should eq(values[:amount])
      row.optional_amount.should eq(values[:optional_amount])
      row.payload.should eq(values[:payload])
      row.numbers.should eq(values[:numbers])
      row.email.should eq(values[:email])
      queries.get_typed_record(id: row.id).should eq(row)
      queries.get_typed_record?(id: row.id).should eq(row)
      queries.lookup_typed_record(lookup: values[:external_id]).aliased_id.should eq(values[:external_id])
      queries.lookup_typed_record?(lookup: values[:external_id]).not_nil!.aliased_id.should eq(values[:external_id])
      queries.list_typed_records.should eq([row])
      connection.query_one("SELECT status::text FROM typed_records WHERE id=$1", row.id.value, as: String).should eq("in-progress")
      queries.set_status(id: row.id, status: Typed::AuthorStatus::Value, optional_status: nil).should eq(1)
      updated = queries.get_typed_record(id: row.id)
      updated.status.to_db.should eq("中文")
      updated.optional_status.should be_nil
    end
  end

  it "handles database null separately from document null and never sends nil to converters" do
    with_typed_store do |queries, _|
      values = typed_values.merge(parent_id: nil, optional_status: nil, statuses: nil, optional_amount: nil, payload: nil, numbers: nil, email: nil)
      row = queries.create_typed_record?(**values).not_nil!
      row.parent_id.should be_nil
      row.optional_status.should be_nil
      row.statuses.should be_nil
      row.optional_amount.should be_nil
      row.payload.should be_nil
      row.numbers.should be_nil
      row.email.should be_nil
      document_null = Example::Document.new(JSON.parse("null"))
      queries.create_typed_record(**values.merge(payload: document_null)).payload.should eq(document_null)
    end
  end

  it "round trips enum arrays with null elements, empty labels and empty arrays" do
    with_typed_store do |queries, _|
      values = typed_values
      row = queries.create_typed_record(**values)
      row.statuses.should eq(values[:statuses])
      queries.create_typed_record(**values.merge(statuses: [] of Typed::AuthorStatus?)).statuses.should eq([] of Typed::AuthorStatus?)
    end
  end

  it "rejects unknown labels and invalid native enum values" do
    expect_raises(ArgumentError, /Unknown public.author_status label/) { Typed::AuthorStatus.from_db("new status") }
    expect_raises(ArgumentError, /Invalid public.author_status enum value/) { Typed::AuthorStatus.new(999).to_db }
    %w(draft in-progress).each { |label| Typed::AuthorStatus.from_db(label).to_db.should eq(label) }
    Typed::AuthorStatus.from_db("").to_db.should eq("")
    %w(nil string argument_error is_a).each { |label| Typed::AuthorStatus.from_db(label).to_db.should eq(label) }
  end

  it "rejects unsupported enum array shapes and leaves the connection usable" do
    with_typed_store do |queries, connection|
      row = queries.create_typed_record(**typed_values)
      connection.exec("UPDATE typed_records SET statuses = '[0:1]={draft,draft}'::author_status[] WHERE id = $1", row.id.value)
      expect_raises(ArgumentError, /lower bound 1/) { queries.get_typed_record(id: row.id) }
      connection.exec("UPDATE typed_records SET statuses = ARRAY[['draft','draft']]::author_status[] WHERE id = $1", row.id.value)
      expect_raises(ArgumentError, /one-dimensional/) { queries.get_typed_record(id: row.id) }
      connection.exec("UPDATE typed_records SET statuses = NULL WHERE id = $1", row.id.value)
      queries.get_typed_record(id: row.id).statuses.should be_nil
    end
  end
end
