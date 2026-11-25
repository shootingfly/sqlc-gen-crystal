module CrSQL
  enum QueryCommand
    One
    Many
    Exec
    ExecRows
    ExecResult
    ExecLastId
    BatchOne
    BatchMany
    BatchExec
    CopyFrom

    def self.from_annotation(value : String) : self
      case value
      when ":one"        then One
      when ":many"       then Many
      when ":exec"       then Exec
      when ":execrows"   then ExecRows
      when ":execresult" then ExecResult
      when ":execlastid" then ExecLastId
      when ":batchone"   then BatchOne
      when ":batchmany"  then BatchMany
      when ":batchexec"  then BatchExec
      when ":copyfrom"   then CopyFrom
      else                    raise Error.new("Unsupported query annotation #{value.inspect}")
      end
    end

    def returns_rows? : Bool
      one? || many? || batch_one? || batch_many?
    end

    def batch? : Bool
      batch_one? || batch_many? || batch_exec?
    end

    def execution? : Bool
      exec? || exec_rows? || exec_result? || exec_last_id?
    end

    def requires_parameter_record? : Bool
      batch? || copy_from?
    end
  end
end
