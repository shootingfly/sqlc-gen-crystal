-- name: InsertStrictValue :one
INSERT INTO strict_values (id, quantity, amount, label, payload, optional_label)
VALUES (sqlc.arg(id), sqlc.arg(quantity), sqlc.arg(amount), sqlc.arg(label), sqlc.arg(payload), sqlc.narg(optional_label))
RETURNING *;

-- name: GetStrictValue :one
SELECT * FROM strict_values WHERE id = sqlc.arg(id);

-- name: InsertKeyedValue :one
INSERT INTO keyed_values (namespace, key, value)
VALUES (sqlc.arg(namespace), sqlc.arg(key), sqlc.narg(value)) RETURNING *;

-- name: GetKeyedValue :one
SELECT * FROM keyed_values WHERE namespace = sqlc.arg(namespace) AND key = sqlc.arg(key);

-- name: InsertGeneratedValue :one
INSERT INTO generated_values (quantity, unit_price)
VALUES (sqlc.arg(quantity), sqlc.arg(unit_price)) RETURNING *;

-- name: GetGeneratedValue :one
SELECT * FROM generated_values WHERE id = sqlc.arg(id);

-- name: UpdateGeneratedValue :one
UPDATE generated_values SET quantity = sqlc.arg(quantity)
WHERE id = sqlc.arg(id) RETURNING *;
