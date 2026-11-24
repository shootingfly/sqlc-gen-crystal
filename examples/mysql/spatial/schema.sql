CREATE TABLE spatial_values (
  id bigint NOT NULL PRIMARY KEY,
  shape geometry NOT NULL,
  optional_shape geometry
);
