CREATE TABLE authors (
  id bigint NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name varchar(255) NOT NULL COMMENT '作者名称',
  bio text COMMENT '作者简介'
) COMMENT = '作者表';

CREATE TABLE type_values (
  id bigint NOT NULL PRIMARY KEY,
  tiny tinyint NOT NULL,
  small smallint NOT NULL,
  medium mediumint NOT NULL,
  regular int NOT NULL,
  large bigint NOT NULL,
  single_value float NOT NULL,
  double_value double NOT NULL,
  amount decimal(12, 2) NOT NULL,
  optional_amount decimal(12, 2),
  flag boolean NOT NULL,
  payload varbinary(255) NOT NULL,
  fixed_payload binary(3),
  blob_payload blob,
  day date NOT NULL,
  moment datetime(6) NOT NULL,
  duration time(6) NOT NULL,
  status enum('active', 'inactive') NOT NULL,
  tags set('a', 'b') NOT NULL
);

CREATE TABLE exact_values (
  id bigint NOT NULL PRIMARY KEY,
  amount decimal(30, 12) NOT NULL
);

CREATE TABLE native_values (
  id bigint unsigned NOT NULL PRIMARY KEY,
  tiny tinyint unsigned NOT NULL,
  small smallint unsigned NOT NULL,
  medium mediumint unsigned NOT NULL,
  regular int unsigned NOT NULL,
  flags bit(64) NOT NULL,
  enabled bit(1) NOT NULL,
  year_value year NOT NULL,
  document json NOT NULL,
  optional_unsigned bigint unsigned,
  optional_document json,
  optional_flags bit(64),
  optional_year year
);

CREATE TABLE temporal_values (
  id bigint NOT NULL PRIMARY KEY,
  moment timestamp(6) NOT NULL COMMENT '发生时间',
  wall_clock datetime(6) NOT NULL COMMENT '本地时间'
) COMMENT = '时间记录表';

CREATE TABLE precise_values (
  id bigint unsigned NOT NULL AUTO_INCREMENT PRIMARY KEY,
  amount decimal(65, 30) NOT NULL COMMENT '精确数值',
  optional_amount decimal(65, 30) COMMENT '可空精确数值'
) COMMENT = '精确数值表';

CREATE TABLE large_values (
  id bigint NOT NULL PRIMARY KEY,
  payload longblob NOT NULL COMMENT '二进制内容'
) COMMENT = '大数据表';

CREATE VIEW author_labels AS
SELECT id, CAST(COALESCE(bio, name) AS CHAR) AS label FROM authors;
