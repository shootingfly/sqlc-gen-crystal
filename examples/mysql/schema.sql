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
