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

describe "crsql commands" do
  it "shows help without reading stdin and supports version and subcommand help" do
    with_project do |directory|
      crsql([] of String, directory)[1].should contain("Usage: crsql")
      crsql(["--version"], directory).should eq({0, "0.1.0\n", ""})
      crsql(["init", "--help"], directory)[1].should contain("--module")
      crsql(["generate", "--help"], directory)[1].should contain("--file")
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
      result = crsql(["generate"], directory)
      result[0].should eq(0), result[2]
      source = File.read(File.join(directory, "src/db/queries.cr"))
      source.should contain("module App::Store")
      source.should contain("def self.open")
      source.should contain("def transaction")
      File.read(unrelated).should eq("not valid Crystal {{")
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
