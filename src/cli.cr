require "./sqlc_gen_crystal"

if ARGV == ["--version"]
  puts SqlcGenCrystal::VERSION
elsif !ARGV.empty? && ARGV != ["/plugin.CodegenService/Generate"]
  STDERR.puts "Usage: sqlc-gen-crystal [--version] (reads a sqlc JSON request from stdin)"
  exit 1
else
  begin
    STDOUT << SqlcGenCrystal.generate(STDIN.gets_to_end)
  rescue ex : SqlcGenCrystal::Error | JSON::ParseException | JSON::SerializableError
    STDERR.puts "sqlc-gen-crystal: #{ex.message}"
    exit 1
  end
end
