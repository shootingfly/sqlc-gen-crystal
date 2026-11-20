require "json"
require "base64"
require "set"
require "./sqlc_gen_crystal/protocol"
require "./sqlc_gen_crystal/names"
require "./sqlc_gen_crystal/type_mapper"
require "./sqlc_gen_crystal/generator"

module SqlcGenCrystal
  VERSION = "0.1.0"

  class Error < Exception
  end

  def self.generate(input : String) : String
    request = Protocol::Request.from_json(input)
    files = Generator.new(request).generate
    {files: files.map { |name, contents| {name: name, contents: Base64.strict_encode(contents)} }}.to_json
  end
end
