require "../spec_helper"

describe CrSQL::Naming do
  it "renames fields and parameter names while escaping Crystal reserved methods" do
    names = CrSQL::Naming.new({"name" => "display_name", "id" => "class"})
    names.fields(["id", "name", "bio"], "column").should eq(["class_", "display_name", "bio"])
  end

  it "renames generated constants by their default snake-case names" do
    names = CrSQL::Naming.new({"authors_row" => "Writer", "create_author_params" => "WriterInput"})
    names.type("AuthorsRow").should eq("Writer")
    names.type("CreateAuthorParams").should eq("WriterInput")
    names.type("GetAuthorRow").should eq("GetAuthorRow")
  end

  it "rejects explicit field collisions while preserving duplicate self-join suffixes" do
    names = CrSQL::Naming.new({"name" => "title", "authors" => "writer"})
    expect_raises(CrSQL::Error, /conflicts between/) { names.fields(["name", "title"], "column") }
    names.fields(["authors", "authors"], "column").should eq(["writer", "writer_2"])
    names.fields(["user-id", "user_id"], "column").should eq(["user_id", "user_id_2"])
  end

  it "rejects code fragments, constant paths, empty targets and helper collisions" do
    ["", "Domain::Writer", "not-valid", "name;raise", "x\#{code}"].each do |value|
      expect_raises(CrSQL::Error, /Invalid rename/) { CrSQL::Naming.new({"name" => value}) }
    end
    expect_raises(CrSQL::Error, /conflicts with/) { CrSQL::Naming.new({"authors_row" => "TimeOfDay"}).type("AuthorsRow") }
  end

  it "detects collisions between renamed result types across queries" do
    queries = [{name: "First", cmd: ":one", text: "SELECT 1", columns: [{name: "value", type: {name: "int4"}}]},
               {name: "Second", cmd: ":one", text: "SELECT 2", columns: [{name: "value", type: {name: "int4"}}]}]
    expect_raises(CrSQL::Error, /result type Same is duplicated/) do
      generated_source(request_with(queries.to_json, {rename: {first_row: "Same", second_row: "Same"}}.to_json))
    end
  end

  it "does not retain model declarations between generations" do
    request = request_with(%([{"name":"Get","cmd":":one","text":"SELECT 1","columns":[{"name":"value","type":{"name":"int4"}}]}]), %({"rename":{"get_row":"Value"}}))
    generator = CrSQL::Generator.new(CrSQL::Protocol::Request.from_json(request))
    generator.generate.should eq(generator.generate)
  end
end
