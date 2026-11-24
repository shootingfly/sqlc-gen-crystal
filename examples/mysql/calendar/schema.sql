CREATE TABLE calendar_values (
  id bigint NOT NULL PRIMARY KEY,
  day date NOT NULL,
  moment datetime(6) NOT NULL,
  optional_day date,
  stamp timestamp(6) NULL DEFAULT NULL
);
