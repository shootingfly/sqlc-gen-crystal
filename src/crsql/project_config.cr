require "yaml"
require "set"

module CrSQL
  class ProjectConfig
    private record Entry, document : YAML::Any, output : String
    private record Section, document : YAML::Any, entries : Array(Entry)
    record StagedOutput, output : String, candidate : String

    getter path : String
    getter directory : String
    getter outputs : Array(String)
    @plugin_names : Set(String)
    @sections : Array(Section)

    def self.load(path : String) : self
      new(path)
    rescue ex : YAML::ParseException | TypeCastError | KeyError
      raise Error.new("Invalid configuration #{path}: #{ex.message}")
    end

    private def initialize(@path : String)
      @directory = File.dirname(path)
      @document = YAML.parse(File.read(path))
      plugins = @document["plugins"].as_a.select do |plugin|
        command = plugin["process"]?.try(&.["cmd"]?).try(&.as_s?)
        command && File.basename(command) == "crsql"
      end
      @plugin_names = plugins.map { |plugin| plugin["name"].as_s }.to_set
      @sections = @document["sql"].as_a.compact_map do |section|
        entries = section["codegen"]?.try(&.as_a).try(&.compact_map do |entry|
          if @plugin_names.includes?(entry["plugin"].as_s)
            Entry.new(entry, File.expand_path(File.join(entry["out"].as_s, "queries.cr"), directory))
          end
        end)
        Section.new(section, entries) if entries && !entries.empty?
      end
      @outputs = @sections.flat_map { |section| section.entries.map(&.output) }
      raise Error.new("No crsql codegen entry found in #{path}") if outputs.empty?
      seen = {} of String => String
      outputs.each do |output|
        identity = output_identity(output)
        if previous = seen[identity]?
          raise Error.new("Multiple crsql entries target the same generated file in #{path}: #{previous.inspect} and #{output.inspect}")
        end
        seen[identity] = output
      end
    end

    def stage(temporary : String) : Tuple(YAML::Any, Array(StagedOutput))
      generated = [] of StagedOutput
      sections = @sections.map do |selected|
        section = YAML::Any.new(selected.document.as_h.dup)
        section.as_h.delete(YAML::Any.new("gen"))
        %w(schema queries).each do |key|
          if value = section[key]?
            paths = value.as_a? || [value]
            relocated = paths.map do |source|
              absolute = File.expand_path(source.as_s, directory)
              YAML::Any.new(Path[absolute].relative_to(temporary).to_s)
            end
            section.as_h[YAML::Any.new(key)] = value.as_a? ? YAML::Any.new(relocated) : relocated.first
          end
        end
        entries = selected.entries.map do |entry|
          staged = YAML::Any.new(entry.document.as_h.dup)
          destination = "output-#{generated.size}"
          staged.as_h[YAML::Any.new("out")] = YAML::Any.new(destination)
          generated << StagedOutput.new(entry.output, File.join(temporary, destination, "queries.cr"))
          staged
        end
        section.as_h[YAML::Any.new("codegen")] = YAML::Any.new(entries)
        section
      end
      document = YAML::Any.new(@document.as_h.dup)
      document.as_h[YAML::Any.new("sql")] = YAML::Any.new(sections)
      document.as_h[YAML::Any.new("plugins")] = YAML::Any.new(@document["plugins"].as_a.select { |plugin| @plugin_names.includes?(plugin["name"].as_s) })
      {document, generated}
    rescue ex : TypeCastError | KeyError
      raise Error.new("Invalid configuration #{path}: #{ex.message}")
    end

    private def output_identity(path : String) : String
      File.realpath(path)
    rescue ex : File::NotFoundError
      # The output file and some of its parent directories may not exist yet.
      directory = File.dirname(path)
      raise ex if directory == path
      parent = output_identity(directory)
      if target = File.readlink?(path)
        return output_identity(Path[target].absolute? ? target : File.join(parent, target))
      end
      File.join(parent, File.basename(path))
    end
  end
end
