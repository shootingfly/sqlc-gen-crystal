module SqlcGenCrystal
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

    def initialize(@directory : String, @output : IO, @error : IO, @executable : String)
    end

    def init(module_name : String)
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
      create_unless_present(schema, sample ? SCHEMA : "-- Add your database schema here.")
      create_unless_present(queries, sample ? QUERIES : "-- Add named queries here, for example: -- name: GetAuthor :one")
      create_unless_present(File.join(@directory, "sqlc.yaml"), config(module_name))
      @output.puts "Next: add the pg driver to shard.yml, then run crsql generate."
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

    private def config(module_name)
      <<-YAML
      version: "2"
      plugins:
        - name: crystal
          process:
            cmd: crsql
            format: json
      sql:
        - engine: postgresql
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
      plugins = document["plugins"].as_a.select do |plugin|
        command = plugin["process"]?.try(&.["cmd"]?).try(&.as_s?)
        command && File.basename(command) == "crsql"
      end.map { |plugin| plugin["name"].as_s }
      files = [] of String
      document["sql"].as_a.each do |section|
        section["codegen"]?.try(&.as_a).try(&.each do |codegen|
          if plugins.includes?(codegen["plugin"].as_s)
            files << File.expand_path(File.join(codegen["out"].as_s, "queries.cr"), File.dirname(path))
          end
        end)
      end
      raise Error.new("No crsql codegen entry found in #{path}") if files.empty?
      files.uniq
    rescue ex : YAML::ParseException | TypeCastError | KeyError
      raise Error.new("Invalid configuration #{path}: #{ex.message}")
    end
  end
end
