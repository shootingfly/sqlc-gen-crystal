-- name: CreateNamedAuthor :one
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio)) RETURNING *;

-- name: GetNamedAuthor :one
SELECT id, name, bio, active FROM authors WHERE id = sqlc.arg(lookup);

-- name: ListNamedAuthorBooks :many
SELECT sqlc.embed(a), sqlc.embed(b) FROM authors a LEFT JOIN books b ON b.author_id = a.id ORDER BY a.id, b.id;

-- name: CreateNamedBook :one
INSERT INTO books (author_id, title) VALUES (sqlc.arg(author_id), sqlc.arg(title)) RETURNING *;

-- name: BatchNamedAuthors :batchone
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio)) RETURNING *;

-- name: CopyNamedAuthors :copyfrom
INSERT INTO authors (name, bio) VALUES (sqlc.arg(name), sqlc.narg(bio));

-- name: NamedAuthorsByList :many
SELECT id AS author_key, name AS label FROM authors WHERE id IN (sqlc.slice('ids')) ORDER BY id;

-- name: LookupNamedStatus :one
SELECT status FROM typed_records WHERE id = sqlc.arg(id);
