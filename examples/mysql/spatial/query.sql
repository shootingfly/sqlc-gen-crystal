-- name: InsertSpatialValue :exec
INSERT INTO spatial_values (id, shape, optional_shape)
VALUES (sqlc.arg(id), sqlc.arg(shape), sqlc.narg(optional_shape));

-- name: GetSpatialValue :one
SELECT * FROM spatial_values WHERE id = sqlc.arg(id);

-- name: SetOptionalShape :execrows
UPDATE spatial_values SET optional_shape = sqlc.narg(shape) WHERE id = sqlc.arg(id);
