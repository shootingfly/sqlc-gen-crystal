-- name: CreateAuthor :execlastid
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;

-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);

-- name: DeleteAuthor :exec
DELETE FROM authors WHERE id = sqlc.arg(id);

-- name: InsertAuthor :execresult
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

-- name: AuthorsByIds :many
SELECT id, name, bio FROM authors
WHERE id IN (sqlc.slice('ids')) AND name <> sqlc.arg(excluded)
ORDER BY id;

-- name: AuthorsByName :one
SELECT id, name, bio FROM authors WHERE name = sqlc.arg(name);

-- name: RepeatedName :many
SELECT id, name, bio FROM authors
WHERE name = sqlc.arg(name) OR bio = sqlc.arg(name) ORDER BY id;

-- name: InsertTypes :exec
INSERT INTO type_values (id, tiny, small, medium, regular, large, single_value, double_value, amount, flag, payload, day, moment, duration, status, tags)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);

-- name: GetTypes :one
SELECT * FROM type_values WHERE id = ?;

-- name: InsertExactValue :exec
INSERT INTO exact_values (id, amount)
VALUES (sqlc.arg(id), CAST(sqlc.arg(amount) AS CHAR));

-- name: GetExactValue :one
SELECT id, CAST(amount AS CHAR) AS amount FROM exact_values WHERE id = sqlc.arg(id);

-- name: GetOptionalAmount :one
SELECT id, CAST(optional_amount AS CHAR) AS amount FROM type_values WHERE id = sqlc.arg(id);

-- name: InsertNativeValues :exec
INSERT INTO native_values (id, tiny, small, medium, regular, flags, enabled, year_value, document)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);

-- name: GetNativeValues :one
SELECT * FROM native_values WHERE id = sqlc.arg(id);

-- name: UpdateNativeOptional :exec
UPDATE native_values SET optional_unsigned = sqlc.narg(value), optional_document = sqlc.narg(document), optional_flags = sqlc.narg(flags), optional_year = sqlc.narg(year_value) WHERE id = sqlc.arg(id);

-- name: NativeValuesByIds :many
SELECT id FROM native_values WHERE id IN (sqlc.slice('ids')) ORDER BY id;

-- name: CountNativeValues :one
SELECT COUNT(*) AS total FROM native_values;

-- name: EchoDuration :one
SELECT CAST(sqlc.arg(duration) AS TIME(6)) AS value;

-- name: EchoMoment :one
SELECT CAST(sqlc.arg(moment) AS DATETIME(6)) AS value;

-- name: SlowValue :one
SELECT CAST(SLEEP(2) + 1 AS SIGNED) AS value;

-- name: ReadExecutionTimeout :one
SELECT CAST(@@session.max_execution_time AS SIGNED) AS value;

-- name: SlowCount :one
SELECT COUNT(*) AS value
FROM authors a CROSS JOIN authors b CROSS JOIN authors c
CROSS JOIN authors d CROSS JOIN authors e CROSS JOIN authors f
WHERE MOD(a.id + b.id + c.id + d.id + e.id + f.id, 17) = 0;

-- name: InsertTemporalValue :exec
INSERT INTO temporal_values (id, moment, wall_clock) VALUES (?, ?, ?);

-- name: GetTemporalValue :one
SELECT moment, wall_clock FROM temporal_values WHERE id = ?;

-- name: CreatePreciseValue :execlastid
INSERT INTO precise_values (amount, optional_amount)
VALUES (sqlc.arg(amount), sqlc.narg(optional_amount));

-- name: InsertLargeValue :exec
INSERT INTO large_values (id, payload) VALUES (sqlc.arg(id), sqlc.arg(payload));

-- name: GetLargeValue :one
SELECT payload FROM large_values WHERE id = sqlc.arg(id);

-- name: InsertPreciseValue :execresult
INSERT INTO precise_values (amount, optional_amount)
VALUES (sqlc.arg(amount), sqlc.narg(optional_amount));

-- name: GetPreciseValue :one
SELECT id, amount, optional_amount FROM precise_values WHERE id = sqlc.arg(id);

-- name: PreciseValuesByAmounts :many
SELECT id FROM precise_values WHERE amount IN (sqlc.slice('amounts')) ORDER BY id;

-- name: SetOptionalPreciseValue :execrows
UPDATE precise_values SET optional_amount = sqlc.narg(amount) WHERE id = sqlc.arg(id);

-- name: ExecutePreciseValue :exec
INSERT INTO precise_values (amount, optional_amount)
VALUES (sqlc.arg(amount), sqlc.narg(optional_amount));

-- name: CountPreciseInsert :execrows
INSERT INTO precise_values (amount, optional_amount)
VALUES (sqlc.arg(amount), sqlc.narg(optional_amount));

-- name: UpsertAuthor :execresult
INSERT INTO authors (id, name) VALUES (sqlc.arg(id), sqlc.arg(name))
ON DUPLICATE KEY UPDATE name = sqlc.arg(updated_name);

-- name: IgnoreAuthor :execresult
INSERT IGNORE INTO authors (id, name) VALUES (sqlc.arg(id), sqlc.arg(name));

-- name: AuthorStats :one
SELECT COUNT(*) AS total, CAST(SUM(id) AS SIGNED) AS sum_id, CAST(AVG(id) AS DOUBLE) AS average_id FROM authors;

-- name: AuthorExpressions :many
SELECT a.id, COALESCE(a.bio, a.name) AS label,
  CAST(CASE WHEN a.bio IS NULL THEN NULL ELSE CHAR_LENGTH(a.bio) END AS SIGNED) AS bio_length,
  CAST(b.bio AS CHAR) AS next_bio
FROM authors a LEFT JOIN authors b ON b.id = a.id + 1 ORDER BY a.id;

-- name: AuthorDocumentFields :one
SELECT id, CAST(JSON_UNQUOTE(JSON_EXTRACT(bio, '$.number')) AS SIGNED) AS number_value,
  CAST(JSON_UNQUOTE(JSON_EXTRACT(bio, '$.text')) AS CHAR) AS text_value
FROM authors WHERE id = sqlc.arg(id);

-- name: GetAuthorLabel :one
SELECT CAST(id AS SIGNED) AS id, CAST(label AS CHAR) AS label
FROM author_labels WHERE id = CAST(sqlc.arg(id) AS SIGNED);

-- name: ListAuthorRanks :many
SELECT id, CAST(ROW_NUMBER() OVER (ORDER BY id) AS SIGNED) AS position
FROM authors ORDER BY id;

-- name: RecursiveSteps :many
WITH RECURSIVE steps(n) AS (
  SELECT CAST(1 AS SIGNED)
  UNION ALL
  SELECT n + 1 FROM steps WHERE n < CAST(sqlc.arg(maximum) AS SIGNED)
)
SELECT CAST(n AS SIGNED) AS value FROM steps ORDER BY n;
