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
