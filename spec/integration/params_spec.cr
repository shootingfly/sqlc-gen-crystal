require "spec"
require "../../examples/postgresql/generated/queries"
require "../../examples/postgresql/generated/typed/queries"
require "../../examples/postgresql/generated/naming/queries"

alias ParamsStore = Example::Store
alias ParamsTyped = Example::TypedStore

private def with_parameter_stores(&)
  url = ENV["DATABASE_URL"]
  url += (url.includes?('?') ? "&" : "?") + "max_pool_size=1&checkout_timeout=2"
  DB.open(url) do |db|
    db.transaction do |tx|
      tx.connection.exec("TRUNCATE books, authors, typed_records RESTART IDENTITY")
      yield ParamsStore::Queries.new(tx), ParamsTyped::Queries.new(tx), Example::NamedStore::Queries.new(tx)
      tx.rollback
    end
  end
end

private def parameter_typed_values
  {
    external_id: Example::ExternalId.new(42_i64), parent_id: nil,
    status: ParamsTyped::AuthorStatus::InProgress, optional_status: nil,
    statuses: [ParamsTyped::AuthorStatus::Draft, nil],
    audit_status: ParamsTyped::AuditAuthorStatus::Enabled, raw_status: "draft",
    amount: Example::DecimalValue.new("123.45"), optional_amount: nil,
    payload: Example::Document.new(JSON.parse(%({"ok":true}))), numbers: nil, email: nil,
  }
end

private def first_record_author(queries, params)
  queries.find_authors_by_ids(params) { |row| return row }
  raise "Expected an author"
end

describe "ordinary query parameter records" do
  it "supports every mutation and strict or optional single-row results on the caller transaction" do
    with_parameter_stores do |queries, _, _|
      input = ParamsStore::CreateAuthorParams.new(name: "Record author", bio: nil)
      first = queries.create_author(input)
      second = queries.create_author?(input).not_nil!
      lookup = ParamsStore::GetAuthorParams.new(first.id)
      queries.get_author(lookup).id.should eq(first.id)
      queries.get_author?(lookup).not_nil!.bio.should be_nil
      queries.get_author?(ParamsStore::GetAuthorParams.new(999_i64)).should be_nil
      expect_raises(DB::NoResultsError) { queries.get_author(ParamsStore::GetAuthorParams.new(999_i64)) }
      duplicate = ParamsStore::FindAuthorByNameParams.new("Record author")
      expect_raises(DB::Error, /more than one row/) { queries.find_author_by_name(duplicate) }
      expect_raises(DB::Error, /more than one row/) { queries.find_author_by_name?(duplicate) }
      queries.rename_author(ParamsStore::RenameAuthorParams.new("Renamed", first.id)).should eq(1_i64)
      queries.deactivate_author(ParamsStore::DeactivateAuthorParams.new(first.id)).should be_nil
      queries.get_author(lookup).active.should be_false
      queries.delete_author(ParamsStore::DeleteAuthorParams.new(second.id)).rows_affected.should eq(1_i64)
      queries.transaction do |nested|
        nested.create_author(input)
        raise DB::Rollback.new
      end
      queries.count_authors.total.should eq(1)
    end
  end

  it "streams array and dynamic-list parameters and releases results after early exits and errors" do
    with_parameter_stores do |queries, _, _|
      first = queries.create_author(ParamsStore::CreateAuthorParams.new("First", nil))
      second = queries.create_author(name: "Second", bio: "Bio")
      input = ParamsStore::FindAuthorsByIdsParams.new([first.id, second.id, nil])
      queries.find_authors_by_ids(input).map(&.id).should eq([first.id, second.id])
      streamed = [] of Int64
      queries.find_authors_by_ids(input) { |row| streamed << row.id }.should be_nil
      streamed.should eq([first.id, second.id])
      queries.find_authors_by_ids(input) { |_| break }
      first_record_author(queries, input).id.should eq(first.id)
      expect_raises(ArgumentError, "record callback") do
        queries.find_authors_by_ids(input) { |_| raise ArgumentError.new("record callback") }
      end
      dynamic = ParamsStore::FindAuthorsByListParams.new("Nobody", [first.id, second.id], ["Nobody"])
      queries.find_authors_by_list(dynamic).map(&.id).should eq([first.id, second.id])
      queries.find_authors_by_list(dynamic) { |_| break }
      expect_raises(ArgumentError, /must not be empty/) do
        queries.find_authors_by_list(ParamsStore::FindAuthorsByListParams.new("Nobody", [] of Int64, ["Nobody"]))
      end
      queries.count_authors.total.should eq(2)
    end
  end

  it "preserves keyword names that match overload arguments and block variables" do
    with_parameter_stores do |queries, _, _|
      input = ParamsStore::ParameterRecordNamesParams.new("input", "output")
      queries.parameter_record_names(input).first.params.should eq("input")
      queries.parameter_record_names(input) { |row| row.row.should eq("output") }
      queries.parameter_record_names(params: "keyword", row: "still works").first.params.should eq("keyword")
    end
  end

  it "retains custom converters, scalar and array enums and nullable fields in records" do
    with_parameter_stores do |_, queries, _|
      values = parameter_typed_values
      record = queries.create_typed_record(ParamsTyped::CreateTypedRecordParams.new(**values))
      record.external_id.should eq(values[:external_id])
      record.statuses.should eq(values[:statuses])
      record.payload.should eq(values[:payload])
      queries.get_typed_record(ParamsTyped::GetTypedRecordParams.new(record.id)).should eq(record)
      params = ParamsTyped::CreateTypedRecordParams.new(**values.merge(parent_id: nil, optional_status: nil, statuses: nil, optional_amount: nil, payload: nil, numbers: nil, email: nil))
      queries.create_typed_record?(params).not_nil!.payload.should be_nil
      queries.set_status(ParamsTyped::SetStatusParams.new(ParamsTyped::AuthorStatus::Draft, nil, record.id)).should eq(1)
    end
  end

  it "applies type and field renames while keeping timeout and transaction settings" do
    with_parameter_stores do |plain, _, queries|
      author = queries.with_timeout(1.second).create_named_author(Example::NamedStore::NewWriter.new(display_name: "Renamed input", bio: nil))
      input = Example::NamedStore::GetNamedAuthorParams.new(author_id: author.id)
      queries.get_named_author(input).display_name.should eq("Renamed input")
      queries.get_named_author?(input).should eq(author)
      error = expect_raises(PQ::PQError) do
        plain.with_timeout(30.milliseconds).wait_for_value(ParamsStore::WaitForValueParams.new(0.1))
      end
      error.field_message(:code).should eq("57014")
      queries.get_named_author(input).should eq(author)
    end
  end
end
