private def __crsql_array_bind(value : Nil)
  nil
end

private def __crsql_array_bind(value : Array)
  value.map { |item| __crsql_array_bind(item) }
end

private def __crsql_array_bind(value : JSON::Any)
  value.to_json
end

private def __crsql_array_bind(value : PG::Interval)
  "#{value.months} months #{value.days} days #{value.microseconds} microseconds"
end
