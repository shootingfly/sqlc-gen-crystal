require "file_utils"
require "./project_config"

module CrSQL
  class Project
    CONFIG_NAMES = %w(sqlc.yaml sqlc.yml sqlc.json)
    SCHEMA       = <<-SQL
      CREATE TABLE authors (
        id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        name text NOT NULL,
        bio text
      );

      COMMENT ON TABLE authors IS '作者表';
      COMMENT ON COLUMN authors.name IS '作者名称';
      COMMENT ON COLUMN authors.bio IS '作者简介';
      SQL
    QUERIES = <<-SQL
      -- name: CreateAuthor :one
      INSERT INTO authors (name, bio)
      VALUES (sqlc.arg(name), sqlc.narg(bio))
      RETURNING id, name, bio;

      -- name: GetAuthor :one
      SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

      -- name: ListAuthors :many
      SELECT id, name, bio FROM authors ORDER BY id;

      -- name: RenameAuthor :execrows
      UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
      SQL

    MYSQL_SCHEMA = <<-SQL
      CREATE TABLE authors (
        id bigint NOT NULL AUTO_INCREMENT PRIMARY KEY,
        name text NOT NULL COMMENT '作者名称',
        bio text COMMENT '作者简介'
      ) COMMENT = '作者表';
      SQL
    MYSQL_QUERIES = <<-SQL
      -- name: CreateAuthor :execlastid
      INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

      -- name: GetAuthor :one
      SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

      -- name: ListAuthors :many
      SELECT id, name, bio FROM authors ORDER BY id;

      -- name: RenameAuthor :execrows
      UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);
      SQL

    SQLITE_SCHEMA = <<-SQL
      CREATE TABLE authors (
        id integer NOT NULL PRIMARY KEY,
        name text NOT NULL,
        bio text
      );
      SQL
    SQLITE_QUERIES = QUERIES

    def initialize(@directory : String, @output : IO, @error : IO, @executable : String)
    end

    def init(module_name : String, engine : String = "postgresql")
      raise Error.new("Unsupported engine #{engine.inspect}") unless %w(postgresql mysql sqlite).includes?(engine)
      Names.validate_module(module_name)
      if existing = CONFIG_NAMES.find { |name| present?(File.join(@directory, name)) }
        raise Error.new("#{existing} already exists; edit it or run crsql generate")
      end
      db = File.join(@directory, "db")
      if present?(db) && !File.directory?(db)
        raise Error.new("db exists and is not a directory")
      end
      schema = File.join(db, "schema.sql")
      queries = File.join(db, "queries.sql")
      [schema, queries].each do |path|
        if present?(path) && !File.file?(path)
          raise Error.new("#{path} is not a regular file")
        end
      end
      sample = !present?(schema) && !present?(queries)
      Dir.mkdir_p(db)
      create_unless_present(schema, sample ? {"postgresql" => SCHEMA, "mysql" => MYSQL_SCHEMA, "sqlite" => SQLITE_SCHEMA}[engine] : "-- Add your database schema here.")
      create_unless_present(queries, sample ? {"postgresql" => QUERIES, "mysql" => MYSQL_QUERIES, "sqlite" => SQLITE_QUERIES}[engine] : "-- Add named queries here, for example: -- name: GetAuthor :one")
      create_unless_present(File.join(@directory, "sqlc.yaml"), config(module_name, engine))
      @output.puts "Next: add the #{{"postgresql" => "pg", "mysql" => "mysql", "sqlite" => "sqlite3"}[engine]} driver to shard.yml, then run crsql generate."
    end

    def generate(file : String?) : Int32
      config = ProjectConfig.load(config_path(file))
      outputs = config.outputs
      sqlc = Process.find_executable("sqlc") || raise Error.new("sqlc was not found. Install it from https://docs.sqlc.dev/en/latest/overview/install.html")
      crystal = Process.find_executable("crystal") || raise Error.new("crystal was not found; it is required to format generated code")
      bin_directory = File.dirname(File.expand_path(@executable))
      env = {"PATH" => bin_directory + Process::PATH_DELIMITER + (ENV["PATH"]? || "")}
      status = Process.run(sqlc, ["generate", "--file", config.path], env: env, chdir: config.directory, output: @output, error: @error)
      return status.exit_code unless status.success?
      outputs.each do |output|
        raise Error.new("Expected generated file was not found: #{output}") unless File.file?(output)
      end
      status = Process.run(crystal, ["tool", "format"] + outputs, output: @output, error: @error)
      @output.puts "Generated Crystal queries." if status.success?
      status.exit_code
    end

    def check(file : String?) : Int32
      config = ProjectConfig.load(config_path(file))
      sqlc = Process.find_executable("sqlc") || raise Error.new("sqlc was not found. Install it from https://docs.sqlc.dev/en/latest/overview/install.html")
      crystal = Process.find_executable("crystal") || raise Error.new("crystal was not found; it is required to format generated code")
      bin_directory = File.dirname(File.expand_path(@executable))
      env = {"PATH" => bin_directory + Process::PATH_DELIMITER + (ENV["PATH"]? || "")}
      temporary = File.tempname("crsql-check-")
      Dir.mkdir(temporary, 0o700)
      begin
        document, staged = config.stage(temporary)
        temporary_config = File.join(temporary, "sqlc.yaml")
        File.write(temporary_config, document.to_yaml)
        status = Process.run(sqlc, ["compile", "--file", temporary_config], env: env, chdir: config.directory, output: @output, error: @error)
        return status.exit_code unless status.success?
        status = Process.run(sqlc, ["generate", "--file", temporary_config], env: env, chdir: config.directory, output: @output, error: @error)
        return status.exit_code unless status.success?
        candidates = staged.map(&.candidate)
        candidates.each do |candidate|
          raise Error.new("Expected generated file was not found: #{candidate}") unless File.file?(candidate)
        end
        # Match generate's formatting before comparing, including for missing files.
        status = Process.run(crystal, ["tool", "format"] + candidates, output: IO::Memory.new, error: @error)
        return status.exit_code unless status.success?
        stale = false
        staged.each do |entry|
          if !File.file?(entry.output) || File.read(entry.output) != File.read(entry.candidate)
            @error.puts "crsql: Generated file is missing or out of date: #{entry.output}"
            stale = true
          end
        end
        if stale
          @error.puts "crsql: Run crsql generate#{file ? " --file #{file.inspect}" : ""} and commit the generated files."
          return 1
        end
        @output.puts "Queries and generated files are up to date."
        0
      ensure
        FileUtils.rm_rf(temporary)
      end
    end

    private def config(module_name, engine)
      <<-YAML
      version: "2"
      plugins:
        - name: crystal
          process:
            cmd: crsql
            format: json
      sql:
        - engine: #{engine}
          schema: db/schema.sql
          queries: db/queries.sql
          codegen:
            - plugin: crystal
              out: src/db
              options:
                module: #{module_name}
      YAML
    end

    private def present?(path)
      File.exists?(path) || File.symlink?(path)
    end

    private def create_unless_present(path, contents)
      if present?(path)
        @output.puts "Preserved #{Path[path].relative_to(@directory)}"
      else
        File.write(path, contents + "\n")
        @output.puts "Created #{Path[path].relative_to(@directory)}"
      end
    end

    private def config_path(file)
      if file
        path = File.expand_path(file, @directory)
        raise Error.new("Configuration not found: #{path}") unless File.file?(path)
        path
      elsif name = CONFIG_NAMES.find { |name| File.file?(File.join(@directory, name)) }
        File.expand_path(name, @directory)
      else
        raise Error.new("No sqlc configuration found. Run crsql init first")
      end
    end
  end
end
