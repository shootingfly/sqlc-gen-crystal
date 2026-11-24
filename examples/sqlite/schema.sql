CREATE TABLE authors (
  id integer NOT NULL PRIMARY KEY,
  name text NOT NULL,
  bio text
);

CREATE TABLE type_values (
  id integer NOT NULL PRIMARY KEY,
  small smallint NOT NULL,
  amount real NOT NULL,
  flag boolean NOT NULL,
  payload blob NOT NULL,
  day date NOT NULL,
  moment datetime NOT NULL,
  optional_moment datetime,
  optional_value text
);

CREATE TABLE work_values (value integer NOT NULL PRIMARY KEY);
