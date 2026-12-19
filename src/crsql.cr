require "json"
require "base64"
require "set"
require "./crsql/protocol"
require "./crsql/query_command"
require "./crsql/query_options"
require "./crsql/names"
require "./crsql/documentation"
require "./crsql/enums"
require "./crsql/type_overrides"
require "./crsql/type_mapper"
require "./crsql/naming"
require "./crsql/runtime_types"
require "./crsql/runtime_control"
require "./crsql/runtime_queries"
require "./crsql/runtime_errors"
require "./crsql/mysql_runtime"
require "./crsql/postgresql_runtime"
require "./crsql/runtime_fragments"
require "./crsql/sql"
require "./crsql/model_emitter"
require "./crsql/query_bindings"
require "./crsql/query_method_emitter"
require "./crsql/generator"

module CrSQL
  VERSION = "1.0.0"

  class Error < Exception
  end

  def self.generate(input : String) : String
    request = Protocol::Request.from_json(input)
    files = Generator.new(request).generate
    {files: files.map { |name, contents| {name: name, contents: Base64.strict_encode(contents)} }}.to_json
  end
end
