require "../spec_helper"

private def nullable_request(options)
  request_with(%([{"name":"OptionalText","cmd":":one","text":"SELECT CAST(value AS TEXT) AS text","columns":[{"name":"text","type":{"name":"text"},"not_null":true}]}]), options)
end

describe "nullable result corrections" do
  it "reads declared nullable expression results and preserves request metadata" do
    request = CrSQL::Protocol::Request.from_json(nullable_request(%({"nullable_results":{"OptionalText":["text"]}})))
    first = CrSQL::Generator.new(request).generate["queries.cr"]
    first.should contain("getter text : String?")
    first.should contain(".read(String?)")
    request.queries.first.columns.first.not_null.should be_true
    CrSQL::Generator.new(request).generate["queries.cr"].should eq(first)
  end

  it "rejects misspelled queries, result columns and duplicate selectors" do
    [%({"nullable_results":{"Missing":["text"]}}), %({"nullable_results":{"OptionalText":["missing"]}}), %({"nullable_results":{"OptionalText":["text","text"]}})].each do |options|
      expect_raises(CrSQL::Error, /nullable_results/) { generated_source(nullable_request(options)) }
    end
  end

  it "rejects a selector when two result columns share its alias" do
    request = JSON.parse(nullable_request(%({"nullable_results":{"OptionalText":["text"]}})))
    columns = request["queries"][0]["columns"].as_a
    columns << JSON.parse(%({"name":"text","original_name":"other_value","type":{"name":"text"},"not_null":true}))
    expect_raises(CrSQL::Error, "nullable_results OptionalText.text must identify exactly one result column") do
      generated_source(request.to_json)
    end
  end

  it "rejects a duplicate query name before applying the first query's column positions" do
    request = JSON.parse(nullable_request(%({"nullable_results":{"OptionalText":["text"]}})))
    request["queries"].as_a << JSON.parse(%({"name":"OptionalText","cmd":":exec","text":"DELETE FROM records"}))
    expect_raises(CrSQL::Error, /Query method "optional_text" is duplicated or reserved/) do
      generated_source(request.to_json)
    end
  end
end
