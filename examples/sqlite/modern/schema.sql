CREATE TABLE strict_values (
  id INTEGER NOT NULL PRIMARY KEY,
  quantity INTEGER NOT NULL,
  amount REAL NOT NULL,
  label TEXT NOT NULL,
  payload BLOB NOT NULL,
  optional_label TEXT
) STRICT;

CREATE TABLE dynamic_values (
  id INTEGER NOT NULL PRIMARY KEY,
  value ANY NOT NULL,
  optional_value ANY
) STRICT;

CREATE TABLE keyed_values (
  namespace TEXT NOT NULL,
  key TEXT NOT NULL,
  value TEXT,
  PRIMARY KEY (namespace, key)
) WITHOUT ROWID;

CREATE TABLE generated_values (
  id INTEGER NOT NULL PRIMARY KEY,
  quantity INTEGER NOT NULL,
  unit_price INTEGER NOT NULL,
  total INTEGER GENERATED ALWAYS AS (quantity * unit_price) STORED NOT NULL,
  doubled INTEGER GENERATED ALWAYS AS (quantity * 2) VIRTUAL NOT NULL
);
