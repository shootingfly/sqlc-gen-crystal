require "spec"
require "../src/crsql"

def request_with(queries : String, options = %({"module":"Test::Store"}), engine = "postgresql")
  %({"settings":{"engine":#{engine.to_json}},"plugin_options":#{Base64.strict_encode(options).to_json},"queries":#{queries}})
end

def generated_source(request : String) : String
  response = JSON.parse(CrSQL.generate(request))
  Base64.decode_string(response["files"][0]["contents"].as_s)
end
