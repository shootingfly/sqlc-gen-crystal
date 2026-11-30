require "spec"
require "json"
require "yaml"
require "file_utils"

private CRSQL = File.expand_path("../../bin/crsql", __DIR__)

private def with_project(&)
  directory = File.tempname("crsql project ", nil)
  Dir.mkdir(directory)
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

private def crsql(args, directory, input = "", env = nil)
  output = IO::Memory.new
  error = IO::Memory.new
  status = Process.run(CRSQL, args, chdir: directory, env: env, input: IO::Memory.new(input), output: output, error: error)
  {status.exit_code, output.to_s, error.to_s}
end

private def executable(path, contents)
  File.write(path, "#!/bin/sh\n" + contents + "\n")
  File.chmod(path, 0o755)
end

private def project_snapshot(directory)
  Dir.glob(File.join(directory, "**", "*")).sort.to_h do |path|
    {path, {File.file?(path) ? File.read(path) : "<directory>", File.info(path).modification_time}}
  end
end

describe "crsql commands" do
  it "shows help without reading stdin and supports version and subcommand help" do
    with_project do |directory|
      crsql([] of String, directory)[1].should contain("Usage: crsql")
      crsql(["--version"], directory).should eq({0, "1.0.0\n", ""})
      crsql(["init", "--help"], directory)[1].should contain("--module")
      crsql(["generate", "--help"], directory)[1].should contain("--file")
      crsql(["check", "--help"], directory)[1].should contain("--file")
      Dir.children(directory).should be_empty
    end
  end

  it "initializes a runnable project and refuses to replace an existing configuration" do
    with_project do |directory|
      result = crsql(["init", "--module", "Demo::Store"], directory)
      result[0].should eq(0), result[2]
      config_path = File.join(directory, "sqlc.yaml")
      config = File.read(config_path)
      YAML.parse(config)["sql"][0]["codegen"][0]["options"]["module"].as_s.should eq("Demo::Store")
      File.read(File.join(directory, "db/schema.sql")).should contain("CREATE TABLE authors")
      File.read(File.join(directory, "db/queries.sql")).should contain("-- name: CreateAuthor :one")
      crsql(["init"], directory)[0].should eq(1)
      File.read(config_path).should eq(config)
    end
  end

  it "initializes and generates a runnable MySQL project" do
    with_project do |directory|
      result = crsql(["init", "--engine", "mysql", "--module", "Demo::MySQL"], directory)
      result[0].should eq(0), result[2]
      config = YAML.parse(File.read(File.join(directory, "sqlc.yaml")))
      config["sql"][0]["engine"].as_s.should eq("mysql")
      File.read(File.join(directory, "db/schema.sql")).should contain("AUTO_INCREMENT")
      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      generated = File.read(File.join(directory, "src/db/queries.cr"))
      generated.should contain(%(require "mysql"))
      generated.should contain(".last_insert_id")
      generated.should_not contain("pg_catalog")
    end
  end

  it "initializes and generates a runnable SQLite project" do
    with_project do |directory|
      result = crsql(["init", "--engine", "sqlite", "--module", "Demo::SQLite"], directory)
      result[0].should eq(0), result[2]
      YAML.parse(File.read(File.join(directory, "sqlc.yaml")))["sql"][0]["engine"].as_s.should eq("sqlite")
      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      generated = File.read(File.join(directory, "src/db/queries.cr"))
      generated.should contain(%(require "sqlite3"))
      generated.should contain("RETURNING id, name, bio")
    end
  end

  it "binds a numbered SQLite scalar after a comment that looks like a slice marker" do
    with_project do |directory|
      crsql(["init", "--engine", "sqlite"], directory)[0].should eq(0)
      File.write(File.join(directory, "db/schema.sql"), "CREATE TABLE items (id INTEGER NOT NULL);\n")
      File.write(File.join(directory, "db/queries.sql"), <<-SQL)
        -- name: ListItems :many
        SELECT id FROM items WHERE id IN (sqlc.slice(ids)) AND id > /*SLICE:ids*/ sqlc.arg(min_id);
        SQL

      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      generated = File.read(File.join(directory, "src/db/queries.cr"))
      generated.should match(/__crsql_dynamic_args\.concat\(__crsql_dynamic_value_0\)\s+__crsql_dynamic_args\.push\(__crsql_dynamic_value_1\)/)
      generated.should contain("AND id > /*SLICE:ids*/ ?2")
    end
  end

  it "rejects an unknown initialization engine without writing files" do
    with_project do |directory|
      crsql(["init", "--engine", "oracle"], directory)[0].should eq(1)
      Dir.children(directory).should be_empty
    end
  end

  it "preserves existing source files and never inserts unrelated sample queries" do
    with_project do |directory|
      Dir.mkdir(File.join(directory, "db"))
      source = "CREATE TABLE customers (id bigint PRIMARY KEY);\n"
      File.write(File.join(directory, "db/schema.sql"), source)
      result = crsql(["init"], directory)
      result[0].should eq(0), result[2]
      File.read(File.join(directory, "db/schema.sql")).should eq(source)
      File.read(File.join(directory, "db/queries.sql")).should_not contain("FROM authors")
    end
  end

  it "rejects invalid options and path conflicts before creating any project files" do
    with_project do |directory|
      crsql(["init", "--module", "bad;code"], directory)[0].should eq(1)
      crsql(["init", "--module"], directory)[0].should eq(1)
      crsql(["init", "surprise"], directory)[0].should eq(1)
      crsql(["generate", "--unknown"], directory)[0].should eq(1)
      crsql(["generate", "surprise"], directory)[0].should eq(1)
      crsql(["check", "--unknown"], directory)[0].should eq(1)
      crsql(["check", "surprise"], directory)[0].should eq(1)
      crsql(["unknown"], directory)[0].should eq(1)
      Dir.children(directory).should be_empty
      File.write(File.join(directory, "db"), "existing file")
      crsql(["init"], directory)[0].should eq(1)
      File.read(File.join(directory, "db")).should eq("existing file")
      File.exists?(File.join(directory, "sqlc.yaml")).should be_false
    end
  end

  it "recognizes alternative existing config filenames and broken config symlinks" do
    %w(sqlc.yml sqlc.json sqlc.yaml).each do |name|
      with_project do |directory|
        if name == "sqlc.yaml"
          File.symlink("missing-config", File.join(directory, name))
        else
          File.write(File.join(directory, name), "{}")
        end
        crsql(["init"], directory)[0].should eq(1)
        File.exists?(File.join(directory, "db")).should be_false
      end
    end
  end

  it "generates and formats a fresh project even when the plugin is not on PATH" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      Dir.mkdir_p(File.join(directory, "src/db"))
      unrelated = File.join(directory, "src/db/handwritten.cr")
      File.write(unrelated, "not valid Crystal {{")
      queries = File.join(directory, "db/queries.sql")
      File.write(queries, File.read(queries).sub("-- name: CreateAuthor :one", "-- name: CreateAuthor :one\n-- Create an author without requiring a biography."))
      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      source = File.read(File.join(directory, "src/db/queries.cr"))
      source.should contain("module App::Store")
      source.should contain("def self.open")
      source.should contain("def transaction")
      source.should contain("Create an author without requiring a biography.")
      source.should contain(%(# Source: "queries.sql"))
      File.read(unrelated).should eq("not valid Crystal {{")
      crsql(["check"], directory)[0].should eq(0)
      generated = File.join(directory, "src/db/queries.cr")
      Process.run("crystal", ["tool", "format", "--check", generated]).success?.should be_true
    end
  end

  it "resolves explicit config paths relative to their containing directory" do
    with_project do |directory|
      child = File.join(directory, "nested app")
      Dir.mkdir(child)
      crsql(["init"], child)[0].should eq(0)
      File.rename(File.join(child, "sqlc.yaml"), File.join(child, "sqlc.yml"))
      result = crsql(["generate", "--file", "nested app/sqlc.yml"], directory)
      result[0].should eq(0), result[2]
      File.exists?(File.join(child, "src/db/queries.cr")).should be_true
      File.exists?(File.join(directory, "src/db/queries.cr")).should be_false
    end
  end

  it "passes database comments from real sqlc metadata into compilable and repeatable Crystal records" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      File.write(File.join(directory, "db/schema.sql"), <<-'SQL')
        CREATE TYPE status AS ENUM ('draft');
        COMMENT ON TYPE status IS '作者状态';
        CREATE TABLE authors (id bigint PRIMARY KEY, name text NOT NULL, state status NOT NULL);
        COMMENT ON TABLE authors IS '作者表';
        COMMENT ON COLUMN authors.name IS E'作者名称\r\n\n  #{not_crystal_code}\r{{ raise "not_crystal_code" }}';
        COMMENT ON COLUMN authors.state IS '作者状态';
        SQL
      File.write(File.join(directory, "db/queries.sql"), <<-'SQL')
        -- name: GetAuthor :one
        -- 获取作者。
        SELECT id, name, state FROM authors WHERE name = sqlc.arg(lookup);
        SQL
      path = File.join(directory, "sqlc.yaml")
      File.write(path, File.read(path) + "          emit_params_struct: true\n")
      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      generated = File.join(directory, "src/db/queries.cr")
      source = File.read(generated)
      source.should contain("# 作者表\n  struct GetAuthorRow")
      source.should contain("# 作者状态\n  enum Status")
      source.should contain("# 作者名称\n    #\n    #   \#{not_crystal_code}\n    # {{ raise \"not_crystal_code\" }}\n    getter name : String")
      source.should contain("getter lookup : String")
      source.should contain("获取作者。")
      errors = IO::Memory.new
      status = Process.run("crystal", ["build", "--no-codegen", generated], chdir: File.expand_path("../..", __DIR__), error: errors)
      status.success?.should be_true, errors.to_s
      crsql(["check"], directory)[0].should eq(0)
      crsql(["generate"], directory)[0].should eq(0)
      File.read(generated).should eq(source)
    end
  end

  it "reports missing or invalid configuration and missing sqlc clearly" do
    with_project do |directory|
      crsql(["generate"], directory)[2].should contain("Run crsql init")
      crsql(["generate", "-f", "missing.yaml"], directory)[2].should contain("Configuration not found")
      crsql(["init"], directory)[0].should eq(0)
      crsql(["generate"], directory, env: {"PATH" => "/usr/bin:/bin"})[2].should contain("sqlc was not found")
      File.write(File.join(directory, "sqlc.yaml"), "plugins: [")
      crsql(["generate"], directory)[2].should contain("Invalid configuration")
    end
  end

  it "preserves a failing sqlc exit code and does not run the formatter" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      tools = File.join(directory, "tools")
      Dir.mkdir(tools)
      executable(File.join(tools, "sqlc"), "printf 'analysis failed\\n' >&2\nexit 23")
      executable(File.join(tools, "crystal"), "printf 'formatter unexpectedly ran\\n' >&2\nexit 0")
      result = crsql(["generate"], directory, env: {"PATH" => tools})
      result[0].should eq(23)
      result[2].should contain("analysis failed")
      result[2].should_not contain("formatter unexpectedly ran")
      File.exists?(File.join(directory, "src/db/queries.cr")).should be_false
    end
  end

  it "preserves formatter failures instead of reporting success" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      tools = File.join(directory, "tools")
      Dir.mkdir(tools)
      executable(File.join(tools, "sqlc"), "/bin/mkdir -p src/db\nprintf 'invalid' > src/db/queries.cr")
      executable(File.join(tools, "crystal"), "printf 'format failed\\n' >&2\nexit 17")
      result = crsql(["generate"], directory, env: {"PATH" => tools})
      result[0].should eq(17)
      result[2].should contain("format failed")
      result[1].should_not contain("Generated Crystal queries.")
    end
  end

  it "keeps plugin stdout restricted to the protocol and errors on stderr" do
    with_project do |directory|
      input = %({"settings":{"engine":"postgresql"},"queries":[]})
      result = crsql(["/plugin.CodegenService/Generate"], directory, input)
      result[0].should eq(0), result[2]
      JSON.parse(result[1])["files"][0]["name"].as_s.should eq("queries.cr")
      result[2].should be_empty
      result = crsql(["/plugin.CodegenService/Generate"], directory, "{bad")
      result[0].should eq(1)
      result[1].should be_empty
      result[2].should start_with("crsql:")
    end
  end
end

describe "crsql check" do
  it "detects missing and stale files and never changes project contents or modification times" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      before = project_snapshot(directory)
      result = crsql(["check"], directory)
      result[0].should eq(1), result[2]
      result[2].should contain("missing or out of date")
      project_snapshot(directory).should eq(before)
      crsql(["generate"], directory)[0].should eq(0)
      before = project_snapshot(directory)
      result = crsql(["check"], directory)
      result[0].should eq(0), result[2]
      result[1].should contain("up to date")
      project_snapshot(directory).should eq(before)

      queries = File.join(directory, "db/queries.sql")
      File.write(queries, File.read(queries).sub("ORDER BY id", "ORDER BY id DESC"))
      before = project_snapshot(directory)
      result = crsql(["check"], directory)
      result[0].should eq(1), result[2]
      result[2].should contain("Run crsql generate")
      project_snapshot(directory).should eq(before)
      crsql(["generate"], directory)[0].should eq(0)
      crsql(["check"], directory)[0].should eq(0)
    end
  end

  it "reports query analysis errors without overwriting generated files" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      crsql(["generate"], directory)[0].should eq(0)
      File.write(File.join(directory, "db/queries.sql"), "-- name: Broken :one\nSELECT missing FROM authors;")
      before = project_snapshot(directory)
      result = crsql(["check"], directory)
      result[0].should_not eq(0)
      result[2].should contain("missing")
      project_snapshot(directory).should eq(before)
    end
  end

  it "handles multiple outputs, list and glob sources while skipping other generators" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      crsql(["generate"], directory)[0].should eq(0)
      Dir.mkdir_p(File.join(directory, "src/second"))
      first = File.read(File.join(directory, "src/db/queries.cr"))
      File.write(File.join(directory, "src/second/queries.cr"), first.sub("module App::Store", "module App::SecondStore"))
      File.write(File.join(directory, "sqlc.yaml"), <<-YAML)
        version: "2"
        plugins:
          - name: crystal
            process:
              cmd: crsql
              format: json
          - name: other
            process:
              cmd: /bin/false
        sql:
          - engine: postgresql
            schema: [db/schema.sql]
            queries: [db/queries*.sql]
            codegen:
              - plugin: crystal
                out: src/db
                options: {module: App::Store}
              - plugin: other
                out: never-generated
          - engine: postgresql
            schema: db/schema.sql
            queries: db/queries.sql
            codegen:
              - plugin: crystal
                out: src/second
                options: {module: App::SecondStore}
          - engine: postgresql
            schema: db/schema.sql
            queries: db/queries.sql
            gen:
              go: {package: unused, out: never-generated-go}
        YAML
      before = project_snapshot(directory)
      result = crsql(["check"], directory)
      result[0].should eq(0), result[2]
      project_snapshot(directory).should eq(before)
      File.write(File.join(directory, "src/second/queries.cr"), "stale")
      result = crsql(["check"], directory)
      result[0].should eq(1)
      result[2].should contain("src/second/queries.cr")
      result[2].should_not contain("src/db/queries.cr")
    end
  end

  it "resolves nested configuration paths with spaces and accepts JSON configuration" do
    with_project do |directory|
      child = File.join(directory, "nested app")
      Dir.mkdir(child)
      crsql(["init"], child)[0].should eq(0)
      File.delete(File.join(child, "sqlc.yaml"))
      File.write(File.join(child, "sqlc.json"), %({"version":"2","plugins":[{"name":"crystal","process":{"cmd":"crsql","format":"json"}}],"sql":[{"engine":"postgresql","schema":"db/schema.sql","queries":"db/queries.sql","codegen":[{"plugin":"crystal","out":"src/db","options":{"module":"App::Store"}}]}]}))
      result = crsql(["generate", "-f", "nested app/sqlc.json"], directory)
      result[0].should eq(0), result[2]
      before = project_snapshot(directory)
      result = crsql(["check", "-f", "nested app/sqlc.json"], directory)
      result[0].should eq(0), result[2]
      project_snapshot(directory).should eq(before)
      crsql(["check"], child)[0].should eq(0)
    end
  end

  it "preserves analysis, generation and formatter failures" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      tools = File.join(directory, "tools")
      Dir.mkdir(tools)
      executable(File.join(tools, "sqlc"), "printf 'analysis failed\\n' >&2\nexit 23")
      executable(File.join(tools, "crystal"), "printf 'formatter unexpectedly ran\\n' >&2\nexit 17")
      result = crsql(["check"], directory, env: {"PATH" => tools})
      result[0].should eq(23)
      result[2].should_not contain("formatter unexpectedly ran")
      executable(File.join(tools, "sqlc"), "if [ \"$1\" = generate ]; then printf 'generation failed\\n' >&2; exit 31; fi")
      result = crsql(["check"], directory, env: {"PATH" => tools})
      result[0].should eq(31)
      result[2].should contain("generation failed")
      File.delete(File.join(tools, "sqlc"))
      result = crsql(["check"], directory, env: {"PATH" => tools + Process::PATH_DELIMITER + ENV["PATH"]})
      result[0].should eq(17)
      result[1].should_not contain("up to date")
      File.exists?(File.join(directory, "src")).should be_false
    end
  end

  it "rejects ambiguous output destinations before running any generator" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      path = File.join(directory, "sqlc.yaml")
      File.write(path, File.read(path) + "      - plugin: crystal\n        out: src/db\n")
      result = crsql(["check"], directory)
      result[0].should eq(1)
      result[2].should contain("same generated file")
    end
  end

  it "rejects outputs under aliased directories before creating the generated files" do
    with_project do |directory|
      crsql(["init", "--engine", "sqlite"], directory)[0].should eq(0)
      Dir.mkdir(File.join(directory, "real"))
      File.symlink("real", File.join(directory, "alias"))
      path = File.join(directory, "sqlc.yaml")
      config = File.read(path).sub("out: src/db", "out: real/generated")
      File.write(path, config + "      - plugin: crystal\n        out: alias/generated\n        options: {module: App::Alternate}\n")

      before = project_snapshot(directory)
      %w(generate check).each do |command|
        result = crsql([command], directory)
        result[0].should eq(1)
        result[1].should be_empty
        result[2].should contain("same generated file")
        result[2].should contain("real/generated/queries.cr")
        result[2].should contain("alias/generated/queries.cr")
        project_snapshot(directory).should eq(before)
      end
    end
  end

  it "rejects a generated file symlink to another output whose file has not been created" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      Dir.mkdir_p(File.join(directory, "src/db"))
      Dir.mkdir(File.join(directory, "src/linked"))
      File.symlink("../db/queries.cr", File.join(directory, "src/linked/queries.cr"))
      path = File.join(directory, "sqlc.yaml")
      File.write(path, File.read(path) + "      - plugin: crystal\n        out: src/linked\n")

      %w(generate check).each do |command|
        result = crsql([command], directory)
        result[0].should eq(1)
        result[2].should contain("same generated file")
        File.exists?(File.join(directory, "src/db/queries.cr")).should be_false
      end
    end
  end

  it "reports invalid source path types as configuration errors" do
    with_project do |directory|
      crsql(["init"], directory)[0].should eq(0)
      path = File.join(directory, "sqlc.yaml")
      File.write(path, File.read(path).sub("schema: db/schema.sql", "schema: [42]"))
      result = crsql(["check"], directory)
      result[0].should eq(1)
      result[2].should start_with("crsql: Invalid configuration")
      result[2].should_not contain("Backtrace")
    end
  end
end
