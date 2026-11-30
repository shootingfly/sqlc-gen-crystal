# Configuration

[简体中文](zh-CN/configuration.md) · [Documentation](../README.md)

[Plugin options](#plugin-options) · [Renaming](#rename-generated-members) · [Type overrides](#type-overrides) · [Documentation comments](#generated-documentation-comments)

Use the [sqlc version 2 configuration](https://docs.sqlc.dev/en/v1.31.1/reference/config.html#version-2). This example uses SQLite. For a different engine, set `engine` to `postgresql` or `mysql` and point it at that engine's schema and queries.

```yaml
version: "2"
plugins:
  - name: crystal
    process:
      cmd: crsql
      format: json
sql:
  - engine: sqlite
    schema: db/schema.sql
    queries: db/queries.sql
    codegen:
      - plugin: crystal
        out: src/db
        options:
          module: App::Store
          emit_params_struct: true
```

`schema`, `queries`, and `out` are relative to the configuration directory. The output file is `<out>/queries.cr`. Multiple entries can use the same plugin, with a distinct output file and Crystal module for each. Entries resolving to the same output file, including through symlinks, are rejected by the wrapper.

Keep the plugin executable basename `crsql`. The wrapper adds its own executable directory to the search path when invoking sqlc. If you call `sqlc generate` directly, make sure it can find the plugin command. See the [sqlc process plugin documentation](https://docs.sqlc.dev/en/v1.31.1/guides/plugins.html#process-plugins).

## Plugin options

Set these on the relevant `codegen` entry under `options`. Options from the sqlc Go generator belong to that generator's own configuration.

| Option | Default | Behavior |
| --- | --- | --- |
| `module` | `DBQueries` | Namespace for generated types and methods. `crsql init` writes `App::Store` unless you pass another name. |
| `emit_params_struct` | `false` | Add an input record overload for ordinary queries with parameters. Keyword calls remain available. Batch and bulk import methods always use parameter records. |
| `emit_table_models` | `false` | Reuse a table record for matching full-table projections. Partial projections or different types, ordering, or nullability keep a query-specific record. |
| `emit_sql_as_comment` | `false` | Include the analyzed query in method documentation. Query comments and source names are included when supplied by sqlc. |
| `requires` | `[]` | Extra Crystal imports. Relative imports resolve from the generated file. |
| `overrides` | `[]` | Customize database type or physical column mappings. See [types and converters](#type-overrides). |
| `rename` | `{}` | Rename fields, parameters, or generated record and enum types. |
| `nullable_results` | `{}` | Mark specific result columns as nullable by query name and result column name. |
| `mysql_unsigned_insert_ids` | `[]` | Opt selected MySQL inserts into full unsigned insert numbers. See [MySQL](mysql.md#unsigned-insert-numbers). |
| `sqlite_time_precision` | `milliseconds` | Use `nanoseconds` to opt into a nine-digit timestamp storage format. See [SQLite](sqlite.md#types-and-storage). |

## Rename generated members

```yaml
options:
  module: App::Store
  emit_table_models: true
  rename:
    name: display_name
    authors_row: Author
```

A lowercase target applies to matching field and parameter names across the module. For a projected alias, use the alias as the key. A target starting with an uppercase letter renames a type. Use the default generated type in snake case as the key, such as `authors_row` for `AuthorsRow`. The configured name is final. The query declaration still determines the method name, and physical column names still determine type overrides.

## Correct result nullability

If an expression can yield a database null, give it a unique output name and opt that column into a nullable result. Use the original query name and the result alias before Crystal renaming.

```yaml
options:
  nullable_results:
    AuthorStats: [average_id]
```

Combine this with an explicit database cast when the analyzer also needs help choosing a type. The option changes the generated result type. It does not alter the database expression or parameter type. Unknown queries and missing or ambiguous result columns are errors.

## Generate and check

```sh
crsql generate --file config/sqlc.yaml
crsql check --file config/sqlc.yaml
```

Without `--file`, crsql looks in the current directory for `sqlc.yaml`, `sqlc.yml`, or `sqlc.json`. `generate` runs sqlc and formats the crsql outputs. `check` stages only crsql entries in temporary files, analyzes and regenerates there, then compares each output to the checked-in file. Out-of-date output exits with status 1 and a regeneration hint. Build and test the application independently to verify custom converters and real database behavior.

## Type overrides

### Choose an override

Set overrides under `codegen.options`. A column rule uses physical column names, even when a query gives the result an alias. With the [PostgreSQL typed example schema](../examples/postgresql/schema.sql), this override reads `typed_records.status` as text while leaving other columns of the same enum type unchanged.

```yaml
options:
  overrides:
    - column: public.typed_records.status
      crystal_type: String
```

| Key | Use |
| --- | --- |
| `column` | A physical column such as `typed_records.status` or `public.typed_records.status`. A whole part can be `*`, as in `'*.*.id'`. Two parts mean the engine's default schema. |
| `db_type` | A database type such as `pg_catalog.numeric`. Use exactly one of `column` and `db_type` per rule. |
| `crystal_type` | The generated non-null Crystal type. |
| `db_read_type` | The non-null type the driver actually reads. Required for unknown database types. |
| `converter` | A Crystal constant providing `from_db` and `to_db`. |
| `nullable` | Use `true` for nullable values, `false` for required values, or omit to match both. |
| `array` | Set to `true` to override the entire database array. The default matches scalars. |

Column rules take precedence over type rules. Among matching column rules, more literal parts take precedence. Overlapping rules of equal specificity are rejected. Outer nullability comes from analysis or `nullable_results`. A scalar override does not apply to each leaf of an array.

### Adapt a domain value

The following PostgreSQL example wraps exact numerics with an application type. It applies to queries on numeric columns, such as `typed_records.amount` in the [sample schema](../examples/postgresql/schema.sql). Put the implementation in `src/types.cr` when `out` is `src/db`.

```yaml
options:
  requires:
    - ../types
  overrides:
    - db_type: pg_catalog.numeric
      crystal_type: ::App::Amount
      converter: ::App::AmountConverter
```

```crystal
require "pg"

module App
  record Amount, text : String

  module AmountConverter
    def self.from_db(value : PG::Numeric) : Amount
      Amount.new(value.to_s)
    end

    def self.to_db(value : Amount) : String
      value.text
    end
  end
end
```

`from_db` receives the driver's non-null value. `to_db` returns a non-null value that the driver can bind. Generated code handles database nulls before invoking the converter. Keep exact values in exact types or decimal text when precision matters. A different Crystal name alone does not convert a driver value. Compile the generated application and test both read and write paths, including nulls, limits, and invalid input.

Full examples with custom identifier and document conversions are in the [repository configuration](../sqlc.yaml) and [sample converters](../examples/postgresql/types.cr). See [PostgreSQL](postgresql.md#types), [MySQL](mysql.md#types), and [SQLite](sqlite.md#types-and-storage) for engine-specific choices.

## Generated documentation comments

Query descriptions and source filenames from sqlc become generated method comments. Set `emit_sql_as_comment: true` to include the analyzed statement, which can contain rewritten placeholders. Record and field comments use the table, column, and enum metadata available to sqlc. Put descriptions in the schema or migrations read by sqlc. Physical column identity stays the same when a query or configuration renames the generated field.

Complete table projections can carry table descriptions. Partial projections, expressions, and parameter records carry descriptions only for fields whose origin is known. See the [sample schema](../examples/postgresql/schema.sql) and [generated result](../examples/postgresql/generated/queries.cr).
