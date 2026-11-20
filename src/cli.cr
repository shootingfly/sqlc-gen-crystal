require "./sqlc_gen_crystal"
require "./sqlc_gen_crystal/cli"

exit SqlcGenCrystal::CLI.new.run(ARGV)
