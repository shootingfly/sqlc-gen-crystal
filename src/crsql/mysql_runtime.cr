module CrSQL::RuntimeMySQL
  AUTH = {{ read_file("#{__DIR__}/runtime/mysql_auth.cr") }}
end
