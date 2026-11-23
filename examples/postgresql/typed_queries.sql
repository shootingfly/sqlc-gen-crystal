-- name: CreateTypedRecord :one
INSERT INTO typed_records (
  external_id, parent_id, status, optional_status, statuses, audit_status, raw_status,
  amount, optional_amount, payload, numbers, email
)
VALUES (
  sqlc.arg(external_id), sqlc.narg(parent_id), sqlc.arg(status), sqlc.narg(optional_status),
  sqlc.narg(statuses), sqlc.arg(audit_status), sqlc.arg(raw_status), sqlc.arg(amount),
  sqlc.narg(optional_amount), sqlc.narg(payload), sqlc.narg(numbers), sqlc.narg(email)
)
RETURNING *;

-- name: GetTypedRecord :one
SELECT * FROM typed_records WHERE id = sqlc.arg(id);

-- name: LookupTypedRecord :one
SELECT external_id AS aliased_id FROM typed_records WHERE external_id = sqlc.arg(lookup);

-- name: ListTypedRecords :many
SELECT * FROM typed_records ORDER BY id;

-- name: SetStatus :execrows
UPDATE typed_records SET status = sqlc.arg(status), optional_status = sqlc.narg(optional_status)
WHERE id = sqlc.arg(id);

-- name: ListNestedTypedRecords :many
SELECT sqlc.embed(a), sqlc.embed(t), count(t.id) OVER () AS total
FROM authors a LEFT JOIN typed_records t ON t.external_id = a.id
ORDER BY a.id;

-- name: FindTypedByList :many
SELECT * FROM typed_records WHERE external_id IN (sqlc.slice('ids')) AND status IN (sqlc.slice('statuses')) ORDER BY id;

-- name: CopyTypedRecords :copyfrom
INSERT INTO typed_records (
  external_id, parent_id, status, optional_status, statuses, audit_status, raw_status,
  amount, optional_amount, payload, numbers, email
) VALUES (
  sqlc.arg(external_id), sqlc.narg(parent_id), sqlc.arg(status), sqlc.narg(optional_status),
  sqlc.narg(statuses), sqlc.arg(audit_status), sqlc.arg(raw_status), sqlc.arg(amount),
  sqlc.narg(optional_amount), sqlc.narg(payload), sqlc.narg(numbers), sqlc.narg(email)
);
