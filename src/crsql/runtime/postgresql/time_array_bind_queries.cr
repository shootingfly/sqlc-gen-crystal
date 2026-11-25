private def __crsql_array_bind(value : TimeOfDay | TimeWithZone)
  value.to_db
end
