require "../spec_helper"

describe "query observer generation" do
  it "reserves the observer helpers with query context" do
    %w(Observer WithObserver).each do |name|
      query = {name: name, filename: "observer.sql", cmd: ":exec", text: "DELETE FROM authors"}
      expect_raises(CrSQL::Error, /observer.sql: query .* duplicated or reserved/) do
        generated_source(request_with([query].to_json))
      end
    end
  end

  it "rejects result, parameter and enum names that collide with observer types" do
    %w(QueryEvent QueryObserver).each do |name|
      query = [{name: "Get", cmd: ":one", text: "SELECT $1",
                params: [{number: 1, column: {name: "value", type: {name: "text"}}}],
                columns: [{name: "value", type: {name: "text"}}]}]
      %w(get_row get_params).each do |key|
        options = {emit_params_struct: true, rename: {key => name}}.to_json
        expect_raises(CrSQL::Error, /conflicts with a builtin or generated helper/) do
          generated_source(request_with(query.to_json, options))
        end
      end
      request = JSON.parse(request_with(%([{"name":"Get","cmd":":one","text":"SELECT value","columns":[{"name":"value","type":{"schema":"public","name":#{name.underscore.to_json}}}]}])))
      request.as_h["catalog"] = JSON.parse({schemas: [{name: "public", enums: [{name: name.underscore, vals: ["value"]}]}]}.to_json)
      expect_raises(CrSQL::Error, /conflicting Crystal constant/) { generated_source(request.to_json) }
    end
  end

  it "keeps the original query name and observes parameter-record overloads only through delegation" do
    queries = [{name: "GetURL", cmd: ":one", text: "SELECT $1", params: [
      {number: 1, column: {name: "value", type: {name: "text"}, not_null: true}},
    ], columns: [{name: "value", type: {name: "text"}, not_null: true}]}]
    source = generated_source(request_with(queries.to_json, %({"emit_params_struct":true})))
    source.should contain("def get_url(params : GetUrlParams)")
    source.scan(%(__crsql_observe("GetURL"))).size.should eq(2)
    source.should_not contain(%(__crsql_observe("get_url")))
  end
end
