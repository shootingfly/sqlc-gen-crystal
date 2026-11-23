-- name: CreateAuthor :one
-- 创建作者，保留可空简介。
INSERT INTO authors (name, bio)
VALUES (sqlc.arg(name), sqlc.narg(bio))
RETURNING id, name, bio, active;

-- name: GetAuthor :one
SELECT id, name, bio, active FROM authors WHERE id = sqlc.arg(id);

-- name: FindAuthorByName :one
SELECT id, name FROM authors WHERE name = sqlc.arg(name);

-- name: ListAuthors :many
SELECT id, name, bio, active FROM authors ORDER BY id;

-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);

-- name: DeactivateAuthor :exec
UPDATE authors SET active = false WHERE id = sqlc.arg(id);

-- name: DeleteAuthor :execresult
DELETE FROM authors WHERE id = sqlc.arg(id);

-- name: CreateBook :one
INSERT INTO books (author_id, title)
VALUES (sqlc.arg(author_id), sqlc.arg(title))
RETURNING id, author_id, title;

-- name: ListAuthorBooks :many
SELECT authors.id AS author_id, books.id AS book_id, books.title
FROM authors LEFT JOIN books ON books.author_id = authors.id
ORDER BY authors.id, books.id;

-- name: CountAuthors :one
SELECT count(*) AS total FROM authors;

-- name: FindAuthorsByIds :many
-- 按编号查找作者；空数组返回空结果。
SELECT id, name FROM authors
WHERE id = ANY(sqlc.arg(ids)::bigint[]) ORDER BY id;

-- name: RoundTripTypes :one
SELECT
  sqlc.arg(small_value)::smallint AS small_value,
  sqlc.arg(integer_value)::integer AS integer_value,
  sqlc.arg(big_value)::bigint AS big_value,
  sqlc.arg(real_value)::real AS real_value,
  sqlc.arg(double_value)::double precision AS double_value,
  sqlc.arg(bool_value)::boolean AS bool_value,
  sqlc.arg(text_value)::text AS text_value,
  sqlc.arg(bytes_value)::bytea AS bytes_value,
  sqlc.arg(date_value)::date AS date_value,
  sqlc.arg(timestamp_value)::timestamp AS timestamp_value,
  sqlc.arg(zoned_value)::timestamptz AS zoned_value,
  sqlc.arg(uuid_value)::uuid AS uuid_value,
  sqlc.arg(json_value)::json AS json_value,
  sqlc.arg(jsonb_value)::jsonb AS jsonb_value,
  sqlc.arg(numeric_value)::numeric AS numeric_value,
  sqlc.arg(interval_value)::interval AS interval_value;

-- name: EchoArray :one
SELECT sqlc.arg(items)::integer[] AS items;

-- name: EchoNullableArray :one
INSERT INTO array_values (id, items)
VALUES (1, sqlc.narg(items)::integer[])
ON CONFLICT (id) DO UPDATE SET items = EXCLUDED.items
RETURNING items;

-- name: LiteralText :one
SELECT '#{not_crystal_code}'::text AS value;

-- name: EchoNullableDocument :one
INSERT INTO document_values (id, payload)
VALUES (1, sqlc.narg(payload)::jsonb)
ON CONFLICT (id) DO UPDATE SET payload = EXCLUDED.payload
RETURNING payload;

-- name: UnusualNames :one
SELECT
  sqlc.arg(rs)::text AS "class",
  sqlc.arg(__sqlc_rs)::text AS "to_s",
  1::integer AS "user-id",
  2::integer AS user_id,
  3::integer AS "3d";

-- name: ParameterRecordNames :many
-- 验证参数名与参数记录和块变量重名时的调用。
SELECT sqlc.arg(params)::text AS params, sqlc.arg(row)::text AS row;

-- name: RoundTripArrays :one
SELECT
  sqlc.arg(small_values)::smallint[] AS small_values,
  sqlc.arg(big_values)::bigint[] AS big_values,
  sqlc.arg(real_values)::real[] AS real_values,
  sqlc.arg(double_values)::double precision[] AS double_values,
  sqlc.arg(bool_values)::boolean[] AS bool_values,
  sqlc.arg(text_values)::text[] AS text_values,
  sqlc.arg(date_values)::date[] AS date_values,
  sqlc.arg(timestamp_values)::timestamp[] AS timestamp_values,
  sqlc.arg(zoned_values)::timestamptz[] AS zoned_values,
  sqlc.arg(numeric_values)::numeric[] AS numeric_values;

-- name: ListNestedAuthorBooks :many
SELECT 41::integer AS before_marker, sqlc.embed(a), sqlc.embed(b), 99::integer AS marker
FROM authors a LEFT JOIN books b ON b.author_id = a.id
ORDER BY a.id, b.id;

-- name: GetNestedAuthorBook :one
SELECT sqlc.embed(a), sqlc.embed(b)
FROM authors a INNER JOIN books b ON b.author_id = a.id
WHERE b.id = sqlc.arg(id);

-- name: ListNestedSelfJoin :many
SELECT sqlc.embed(a), sqlc.embed(other)
FROM authors a LEFT JOIN authors other ON other.id = a.id + 1
ORDER BY a.id;

-- name: ListNestedRightJoin :many
SELECT sqlc.embed(a), sqlc.embed(b)
FROM authors a RIGHT JOIN books b ON a.id = -b.author_id
ORDER BY b.id;

-- name: ListNestedFullJoin :many
SELECT sqlc.embed(a), sqlc.embed(b)
FROM authors a FULL JOIN books b ON a.id = -b.author_id
ORDER BY a.id NULLS LAST, b.id NULLS LAST;

-- name: ListNestedPresence :many
SELECT sqlc.embed(p), 17::integer AS marker
FROM authors a LEFT JOIN presence_samples p ON p.active = false
ORDER BY a.id;

-- name: FindAuthorsByList :many
SELECT id, name FROM authors
WHERE name <> sqlc.arg(excluded) AND id IN (sqlc.slice('ids'))
  AND (name IN (sqlc.slice('names')) OR id IN (sqlc.slice('ids')))
  AND '$1' = '$1' AND $$literal $2$$ = $$literal $2$$ /* nested /* $3 */ $1 */
ORDER BY id;

-- name: DeleteAuthorsByList :execrows
DELETE FROM authors WHERE id IN (sqlc.slice('ids')) AND name <> sqlc.arg(excluded);

-- name: BatchCreateAuthors :batchone
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio)) RETURNING *;

-- name: BatchFindAuthors :batchone
SELECT id, name FROM authors WHERE name = sqlc.arg(name);

-- name: BatchListAuthors :batchmany
SELECT id, name FROM authors WHERE id >= sqlc.arg(min_id) ORDER BY id;

-- name: BatchRenameAuthors :batchexec
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);

-- name: BatchAuthorsByList :batchmany
SELECT id, name FROM authors WHERE id IN (sqlc.slice('ids')) ORDER BY id;

-- name: CopyAuthors :copyfrom
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

-- name: CopyArraySamples :copyfrom
INSERT INTO array_samples (id, matrix, cube, statuses, uuids, data, payload, amount, duration, moment, enabled)
VALUES (sqlc.arg(id), sqlc.narg(matrix), sqlc.narg(cube), sqlc.narg(statuses), sqlc.narg(uuids),
        sqlc.narg(data), sqlc.narg(payload), sqlc.narg(amount), sqlc.narg(duration), sqlc.narg(moment), sqlc.narg(enabled));

-- name: GetArraySample :one
SELECT * FROM array_samples WHERE id = sqlc.arg(id);

-- name: SaveArraySample :one
INSERT INTO array_samples (id, matrix, cube, statuses, uuids)
VALUES (sqlc.arg(id), sqlc.narg(matrix), sqlc.narg(cube), sqlc.narg(statuses), sqlc.narg(uuids))
ON CONFLICT (id) DO UPDATE SET matrix = EXCLUDED.matrix, cube = EXCLUDED.cube, statuses = EXCLUDED.statuses, uuids = EXCLUDED.uuids
RETURNING *;

-- name: ListNestedArraySamples :many
SELECT sqlc.embed(a), sqlc.embed(s)
FROM authors a LEFT JOIN array_samples s ON s.id = a.id ORDER BY a.id;

-- name: SaveCommonValue :one
INSERT INTO common_values (id, clock, zoned_clock, clocks, zoned_clocks, documents, binary_documents, binaries, durations)
VALUES (sqlc.arg(id), sqlc.arg(clock), sqlc.narg(zoned_clock), sqlc.narg(clocks), sqlc.narg(zoned_clocks),
        sqlc.narg(documents), sqlc.narg(binary_documents), sqlc.narg(binaries), sqlc.narg(durations))
ON CONFLICT (id) DO UPDATE SET clock = EXCLUDED.clock, zoned_clock = EXCLUDED.zoned_clock, clocks = EXCLUDED.clocks,
  zoned_clocks = EXCLUDED.zoned_clocks, documents = EXCLUDED.documents, binary_documents = EXCLUDED.binary_documents,
  binaries = EXCLUDED.binaries, durations = EXCLUDED.durations
RETURNING *;

-- name: GetCommonValue :one
SELECT * FROM common_values WHERE id = sqlc.arg(id);

-- name: ListCommonValues :many
SELECT * FROM common_values ORDER BY id;

-- name: CopyCommonValues :copyfrom
INSERT INTO common_values (id, clock, zoned_clock, clocks, zoned_clocks, documents, binary_documents, binaries, durations)
VALUES (sqlc.arg(id), sqlc.arg(clock), sqlc.narg(zoned_clock), sqlc.narg(clocks), sqlc.narg(zoned_clocks),
        sqlc.narg(documents), sqlc.narg(binary_documents), sqlc.narg(binaries), sqlc.narg(durations));

-- name: ListNestedCommonValues :many
SELECT sqlc.embed(a), sqlc.embed(c) FROM authors a LEFT JOIN common_values c ON c.id = a.id ORDER BY a.id;

-- name: ExtraScalarTypes :one
SELECT sqlc.arg(document)::xml AS document, sqlc.arg(object_id)::oid AS object_id;

-- name: ReadStatementTimeout :one
SELECT current_setting('statement_timeout')::text AS configured_timeout, pg_backend_pid()::integer AS backend_id;

-- name: WaitForValue :one
SELECT 1::integer AS value FROM pg_sleep(sqlc.arg(seconds)::double precision);

-- name: WaitForValues :many
SELECT i::integer AS value FROM pg_sleep(sqlc.arg(seconds)::double precision), generate_series(1, 3) AS i;

-- name: RenameAuthorAfterWait :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id)
  AND (SELECT count(*) FROM pg_sleep(sqlc.arg(seconds)::double precision)) = 1;

-- name: BatchCreateAuthorsAfterWait :batchone
INSERT INTO authors (name, bio)
SELECT sqlc.arg(name)::text, sqlc.narg(bio)::text FROM pg_sleep(sqlc.arg(seconds)::double precision)
RETURNING *;

-- name: TimeoutParameterNames :one
SELECT sqlc.arg(statement_timeout)::integer AS setting_value, sqlc.arg(__crsql_executor)::text AS value;
