-- sqlc 1.31.1 cannot parse MySQL spatial declarations. This catalog-only
-- projection describes their binary transport; create the real database with
-- schema.sql instead. Explicit column overrides preserve geometry semantics.
CREATE TABLE spatial_values (
  id bigint NOT NULL PRIMARY KEY,
  shape blob NOT NULL,
  optional_shape blob
);
