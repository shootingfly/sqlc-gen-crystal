require "./crsql"
require "./crsql/cli"

exit CrSQL::CLI.new.run(ARGV)
