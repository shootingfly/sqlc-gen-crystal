require "option_parser"
require "yaml"
require "./project"

module CrSQL
  class CLI
    HELP = <<-TEXT
      Usage: crsql <command> [options]

      Commands:
        init      Create sqlc.yaml, db/schema.sql and db/queries.sql
        generate  Generate and format Crystal queries using sqlc
        check     Check queries and generated files without changing the project

      Options:
        -h, --help     Show help
        -v, --version  Show version
      TEXT

    def initialize(@input : IO = STDIN, @output : IO = STDOUT, @error : IO = STDERR, @directory : String = Dir.current,
                   @executable : String = Process.executable_path || PROGRAM_NAME)
    end

    def run(args : Array(String)) : Int32
      case args.first?
      when nil, "--help", "-h"
        raise Error.new("Unexpected arguments") if args.size > 1
        @output.puts HELP
      when "--version", "-v"
        raise Error.new("Unexpected arguments") if args.size > 1
        @output.puts VERSION
      when "/plugin.CodegenService/Generate"
        raise Error.new("Unexpected plugin arguments") unless args.size == 1
        @output << CrSQL.generate(@input.gets_to_end)
      when "init"
        module_name = "App::Store"
        engine = "postgresql"
        help = false
        parser = OptionParser.new do |options|
          options.banner = "Usage: crsql init [--module App::Store] [--engine postgresql|mysql|sqlite]"
          options.on("--engine NAME", "Database engine: postgresql, mysql or sqlite") { |value| engine = value }
          options.on("--module NAME", "Namespace for generated queries") { |value| module_name = value }
          options.on("-h", "--help", "Show help") { help = true }
          options.unknown_args { |before, after| reject_arguments(before + after) }
        end
        parser.parse(args[1..])
        if help
          @output.puts parser
        else
          Project.new(@directory, @output, @error, @executable).init(module_name, engine)
        end
      when "generate", "check"
        command = args.first
        config : String? = nil
        help = false
        parser = OptionParser.new do |options|
          options.banner = "Usage: crsql #{command} [-f sqlc.yaml]"
          options.on("-f FILE", "--file FILE", "Path to sqlc configuration") { |value| config = value }
          options.on("-h", "--help", "Show help") { help = true }
          options.unknown_args { |before, after| reject_arguments(before + after) }
        end
        parser.parse(args[1..])
        if help
          @output.puts parser
        else
          project = Project.new(@directory, @output, @error, @executable)
          return command == "check" ? project.check(config) : project.generate(config)
        end
      else
        raise Error.new("Unknown command #{args.first.inspect}. Run crsql --help")
      end
      0
    rescue ex : Error | OptionParser::Exception | JSON::ParseException | JSON::SerializableError | IO::Error
      @error.puts "crsql: #{ex.message}"
      1
    end

    private def reject_arguments(args)
      raise Error.new("Unexpected arguments: #{args.join(" ")}") unless args.empty?
    end
  end
end
