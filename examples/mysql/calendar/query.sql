-- name: InsertCalendarValue :exec
INSERT INTO calendar_values (id, day, moment, optional_day, stamp)
VALUES (sqlc.arg(id), sqlc.arg(day), sqlc.arg(moment), sqlc.narg(optional_day), sqlc.narg(stamp));

-- name: GetCalendarValue :one
SELECT * FROM calendar_values WHERE id = sqlc.arg(id);

-- name: CalendarValuesByDays :many
SELECT id, day FROM calendar_values WHERE day IN (sqlc.slice('days')) ORDER BY id;
