-- name: CreateAuthor :one
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio)) RETURNING id, name, bio;

-- name: InsertAuthor :execlastid
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

-- name: GetAuthor :one
SELECT id, name, bio FROM authors WHERE id = sqlc.arg(id);

-- name: ListAuthors :many
SELECT id, name, bio FROM authors ORDER BY id;

-- name: AuthorsByName :one
SELECT id, name, bio FROM authors WHERE name = sqlc.arg(name);

-- name: RenameAuthor :execrows
UPDATE authors SET name = sqlc.arg(name) WHERE id = sqlc.arg(id);

-- name: DeleteAuthor :exec
DELETE FROM authors WHERE id = sqlc.arg(id);

-- name: InsertResult :execresult
INSERT INTO authors (name) VALUES (sqlc.arg(name));

-- name: AuthorsByIds :many
SELECT id, name, bio FROM authors WHERE id IN (sqlc.slice('ids')) AND name <> sqlc.arg(excluded) ORDER BY id;

-- name: AuthorsByLists :many
SELECT id, name, bio FROM authors
WHERE (id IN (sqlc.slice('first_ids')) OR id IN (sqlc.slice('second_ids')))
AND (name = sqlc.arg(name) OR bio = sqlc.arg(name)) ORDER BY id;

-- name: InsertTypes :exec
INSERT INTO type_values (id, small, amount, flag, payload, day, moment, optional_value)
VALUES (?, ?, ?, ?, ?, ?, ?, sqlc.narg(optional_value));

-- name: GetTypes :one
SELECT * FROM type_values WHERE id = ?;

-- name: AuthorsByRepeatedIds :many
SELECT id, name, bio FROM authors
WHERE id IN (sqlc.slice('ids')) OR id IN (sqlc.slice('ids'))
ORDER BY id;

-- name: AuthorsByRepeatedMixedLists :many
SELECT id, name, bio FROM authors
WHERE name <> sqlc.arg(excluded)
AND (id IN (sqlc.slice('ids')) OR id IN (sqlc.slice('other_ids')) OR id IN (sqlc.slice('ids')))
AND (name = sqlc.arg(name) OR bio = sqlc.arg(name))
ORDER BY id;

-- name: GetOptionalText :one
SELECT id, CAST(optional_value AS TEXT) AS value FROM type_values WHERE id = sqlc.arg(id);

-- name: GetAuthorWithOptionalTypes :many
SELECT a.id, CAST(t.optional_value AS TEXT) AS value
FROM authors a LEFT JOIN type_values t ON t.id = a.id ORDER BY a.id;

-- name: UpdateOptionalMoment :exec
UPDATE type_values SET optional_moment = sqlc.narg(moment) WHERE id = sqlc.arg(id);

-- name: SlowTotal :one
SELECT CAST(SUM(a.value * b.value + c.value) AS INTEGER) AS total
FROM work_values a CROSS JOIN work_values b CROSS JOIN work_values c CROSS JOIN work_values d;

-- name: SlowInsert :exec
INSERT INTO authors (name)
SELECT CAST(a.value AS TEXT) FROM work_values a CROSS JOIN work_values b CROSS JOIN work_values c;

-- name: StreamSequence :many
SELECT CAST(a.value + b.value * 100 + c.value * 10000 AS INTEGER) AS value
FROM work_values a CROSS JOIN work_values b CROSS JOIN work_values c;

-- name: InsertCalendarValue :exec
INSERT INTO calendar_values (id, upper_datetime, mixed_datetime, lower_datetime, upper_timestamp, mixed_timestamp, optional_datetime)
VALUES (sqlc.arg(id), sqlc.arg(upper_datetime), sqlc.arg(mixed_datetime), sqlc.arg(lower_datetime), sqlc.arg(upper_timestamp), sqlc.arg(mixed_timestamp), sqlc.narg(optional_datetime));

-- name: GetCalendarValue :one
SELECT * FROM calendar_values WHERE id = sqlc.arg(id);

-- name: UpsertAuthor :one
INSERT INTO authors (id, name) VALUES (sqlc.arg(id), sqlc.arg(name))
ON CONFLICT(id) DO UPDATE SET name = excluded.name
RETURNING id, name, bio;

-- name: IgnoreAuthor :one
INSERT INTO authors (id, name) VALUES (sqlc.arg(id), sqlc.arg(name))
ON CONFLICT(id) DO NOTHING RETURNING id, name, bio;

-- name: IgnoreAuthorResult :execresult
INSERT INTO authors (id, name) VALUES (sqlc.arg(id), sqlc.arg(name))
ON CONFLICT(id) DO NOTHING;

-- name: RenameAllAuthors :many
UPDATE authors SET name = sqlc.arg(name) RETURNING id, name, bio;

-- name: AuthorStats :one
SELECT COUNT(*) AS total, CAST(SUM(id) AS INTEGER) AS sum_id, CAST(AVG(id) AS REAL) AS average_id FROM authors;

-- name: AuthorExpressions :many
SELECT a.id, COALESCE(a.bio, a.name) AS label,
  CAST(CASE WHEN a.bio IS NULL THEN NULL ELSE length(a.bio) END AS INTEGER) AS bio_length,
  CAST(b.bio AS TEXT) AS next_bio
FROM authors a LEFT JOIN authors b ON b.id = a.id + 1 ORDER BY a.id;

-- name: AuthorDocumentFields :one
SELECT id, CAST(json_extract(bio, '$.number') AS INTEGER) AS number_value,
  CAST(json_extract(bio, '$.text') AS TEXT) AS text_value
FROM authors WHERE id = sqlc.arg(id);

-- name: GetAuthorLabel :one
SELECT CAST(id AS INTEGER) AS id, CAST(label AS TEXT) AS label
FROM author_labels WHERE id = CAST(sqlc.arg(id) AS INTEGER);

-- name: ListAuthorRanks :many
SELECT id, CAST(ROW_NUMBER() OVER (ORDER BY id) AS INTEGER) AS position
FROM authors ORDER BY id;

-- name: RecursiveSteps :many
WITH RECURSIVE steps(n) AS (
  SELECT CAST(1 AS INTEGER)
  UNION ALL
  SELECT n + 1 FROM steps WHERE n < CAST(sqlc.arg(maximum) AS INTEGER)
)
SELECT CAST(n AS INTEGER) AS value FROM steps ORDER BY n;
