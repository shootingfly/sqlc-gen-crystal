require "file_utils"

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
      path = config_path(file)
      outputs = generated_files(path)
      sqlc = Process.find_executable("sqlc") || raise Error.new("sqlc was not found. Install it from https://docs.sqlc.dev/en/latest/overview/install.html")
      crystal = Process.find_executable("crystal") || raise Error.new("crystal was not found; it is required to format generated code")
      bin_directory = File.dirname(File.expand_path(@executable))
      env = {"PATH" => bin_directory + Process::PATH_DELIMITER + (ENV["PATH"]? || "")}
      status = Process.run(sqlc, ["generate", "--file", path], env: env, chdir: File.dirname(path), output: @output, error: @error)
      return status.exit_code unless status.success?
      outputs.each do |output|
        raise Error.new("Expected generated file was not found: #{output}") unless File.file?(output)
      end
      status = Process.run(crystal, ["tool", "format"] + outputs, output: @output, error: @error)
      @output.puts "Generated Crystal queries." if status.success?
      status.exit_code
    end

    def check(file : String?) : Int32
      path = config_path(file)
      outputs = generated_files(path)
      sqlc = Process.find_executable("sqlc") || raise Error.new("sqlc was not found. Install it from https://docs.sqlc.dev/en/latest/overview/install.html")
      crystal = Process.find_executable("crystal") || raise Error.new("crystal was not found; it is required to format generated code")
      bin_directory = File.dirname(File.expand_path(@executable))
      env = {"PATH" => bin_directory + Process::PATH_DELIMITER + (ENV["PATH"]? || "")}
      temporary = File.tempname("crsql-check-")
      Dir.mkdir(temporary, 0o700)
      begin
        staged = check_configuration(path, temporary)
        temporary_config = File.join(temporary, "sqlc.yaml")
        File.write(temporary_config, staged[0].to_yaml)
        status = Process.run(sqlc, ["compile", "--file", temporary_config], env: env, chdir: File.dirname(path), output: @output, error: @error)
        return status.exit_code unless status.success?
        status = Process.run(sqlc, ["generate", "--file", temporary_config], env: env, chdir: File.dirname(path), output: @output, error: @error)
        return status.exit_code unless status.success?
        candidates = staged[1]
        candidates.each do |candidate|
          raise Error.new("Expected generated file was not found: #{candidate}") unless File.file?(candidate)
        end
        # Match generate's formatting before comparing, including for missing files.
        status = Process.run(crystal, ["tool", "format"] + candidates, output: IO::Memory.new, error: @error)
        return status.exit_code unless status.success?
        stale = false
        outputs.zip(candidates).each do |output, candidate|
          if !File.file?(output) || File.read(output) != File.read(candidate)
            @error.puts "crsql: Generated file is missing or out of date: #{output}"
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

    private def check_configuration(path, temporary)
      document = YAML.parse(File.read(path))
      plugins = crsql_plugins(document)
      selected = [] of YAML::Any
      candidates = [] of String
      document["sql"].as_a.each do |section|
        entries = section["codegen"]?.try(&.as_a.select { |entry| plugins.includes?(entry["plugin"].as_s) }) || [] of YAML::Any
        next if entries.empty?
        section.as_h.delete(YAML::Any.new("gen"))
        section.as_h[YAML::Any.new("codegen")] = YAML::Any.new(entries)
        %w(schema queries).each do |key|
          if value = section[key]?
            paths = value.as_a? || [value]
            relocated = paths.map do |source|
              absolute = File.expand_path(source.as_s, File.dirname(path))
              YAML::Any.new(Path[absolute].relative_to(temporary).to_s)
            end
            section.as_h[YAML::Any.new(key)] = value.as_a? ? YAML::Any.new(relocated) : relocated.first
          end
        end
        entries.each do |entry|
          directory = "output-#{candidates.size}"
          entry.as_h[YAML::Any.new("out")] = YAML::Any.new(directory)
          candidates << File.join(temporary, directory, "queries.cr")
        end
        selected << section
      end
      document.as_h[YAML::Any.new("sql")] = YAML::Any.new(selected)
      document.as_h[YAML::Any.new("plugins")] = YAML::Any.new(document["plugins"].as_a.select { |plugin| plugins.includes?(plugin["name"].as_s) })
      {document, candidates}
    rescue ex : YAML::ParseException | TypeCastError | KeyError
      raise Error.new("Invalid configuration #{path}: #{ex.message}")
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

    private def generated_files(path) : Array(String)
      document = YAML.parse(File.read(path))
      plugins = crsql_plugins(document)
      files = [] of String
      document["sql"].as_a.each do |section|
        section["codegen"]?.try(&.as_a).try(&.each do |codegen|
          if plugins.includes?(codegen["plugin"].as_s)
            files << File.expand_path(File.join(codegen["out"].as_s, "queries.cr"), File.dirname(path))
          end
        end)
      end
      raise Error.new("No crsql codegen entry found in #{path}") if files.empty?
      raise Error.new("Multiple crsql entries target the same generated file in #{path}") unless files.uniq.size == files.size
      files
    rescue ex : YAML::ParseException | TypeCastError | KeyError
      raise Error.new("Invalid configuration #{path}: #{ex.message}")
    end

    private def crsql_plugins(document) : Array(String)
      plugins = document["plugins"].as_a.select do |plugin|
        command = plugin["process"]?.try(&.["cmd"]?).try(&.as_s?)
        command && File.basename(command) == "crsql"
      end.map { |plugin| plugin["name"].as_s }
      plugins
    end
  end
end
