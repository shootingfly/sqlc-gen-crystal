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

CREATE TABLE calendar_values (
  id integer NOT NULL PRIMARY KEY,
  upper_datetime DATETIME NOT NULL,
  mixed_datetime DateTime NOT NULL,
  lower_datetime datetime NOT NULL,
  upper_timestamp TIMESTAMP NOT NULL,
  mixed_timestamp TimeStamp NOT NULL,
  optional_datetime DATETIME
);

CREATE VIEW author_labels AS
SELECT id, CAST(COALESCE(bio, name) AS TEXT) AS label FROM authors;
