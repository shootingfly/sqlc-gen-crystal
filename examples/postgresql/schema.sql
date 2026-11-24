CREATE TABLE authors (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name text NOT NULL,
  bio text,
  active boolean NOT NULL DEFAULT true
);

COMMENT ON TABLE authors IS '作者表';
COMMENT ON COLUMN authors.name IS '作者名称';
COMMENT ON COLUMN authors.bio IS '作者简介';
COMMENT ON COLUMN authors.active IS '启用状态';

CREATE TABLE books (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  author_id bigint NOT NULL REFERENCES authors(id),
  title text NOT NULL
);

COMMENT ON TABLE books IS '图书表';
COMMENT ON COLUMN books.author_id IS '作者编号';
COMMENT ON COLUMN books.title IS '图书名称';

CREATE TABLE array_values (
  id bigint PRIMARY KEY,
  items integer[]
);

COMMENT ON TABLE array_values IS '数组样本表';
COMMENT ON COLUMN array_values.items IS '数组元素';

CREATE TABLE document_values (
  id bigint PRIMARY KEY,
  payload jsonb
);

COMMENT ON TABLE document_values IS '文档样本表';
COMMENT ON COLUMN document_values.payload IS '文档内容';

CREATE TYPE author_status AS ENUM ('draft', 'in-progress', 'in progress', 'NULL', '中文', '', 'nil', 'string', 'argument_error', 'is_a');
COMMENT ON TYPE author_status IS '作者状态';
CREATE SCHEMA audit;
CREATE TYPE audit.author_status AS ENUM ('disabled', 'enabled');
COMMENT ON TYPE audit.author_status IS '审核状态';
CREATE DOMAIN email_address AS text;

CREATE TABLE typed_records (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  external_id bigint NOT NULL,
  parent_id bigint,
  status author_status NOT NULL,
  optional_status author_status,
  statuses author_status[],
  audit_status audit.author_status NOT NULL,
  raw_status author_status NOT NULL,
  amount numeric NOT NULL,
  optional_amount numeric,
  payload jsonb,
  numbers integer[],
  email email_address
);

COMMENT ON TABLE typed_records IS '类型样本表';
COMMENT ON COLUMN typed_records.external_id IS '外部编号';
COMMENT ON COLUMN typed_records.parent_id IS '父级编号';
COMMENT ON COLUMN typed_records.status IS '记录状态';
COMMENT ON COLUMN typed_records.optional_status IS '备用状态';
COMMENT ON COLUMN typed_records.statuses IS '状态列表';
COMMENT ON COLUMN typed_records.audit_status IS '审核状态';
COMMENT ON COLUMN typed_records.raw_status IS '原始状态';
COMMENT ON COLUMN typed_records.amount IS '金额';
COMMENT ON COLUMN typed_records.optional_amount IS '备用金额';
COMMENT ON COLUMN typed_records.payload IS '文档内容';
COMMENT ON COLUMN typed_records.numbers IS '数字列表';
COMMENT ON COLUMN typed_records.email IS '邮箱地址';

CREATE TABLE presence_samples (
  active boolean NOT NULL,
  note text
);

COMMENT ON TABLE presence_samples IS '存在标识样本表';
COMMENT ON COLUMN presence_samples.active IS '启用状态';
COMMENT ON COLUMN presence_samples.note IS '备注';

CREATE TABLE array_samples (
  id bigint PRIMARY KEY,
  matrix integer[][],
  cube text[][][],
  statuses author_status[][],
  uuids uuid[],
  data bytea,
  payload jsonb,
  amount numeric,
  duration interval,
  moment timestamptz,
  enabled boolean
);

COMMENT ON TABLE array_samples IS '数组导入样本表';
COMMENT ON COLUMN array_samples.matrix IS '数字矩阵';
COMMENT ON COLUMN array_samples.cube IS '文本立方';
COMMENT ON COLUMN array_samples.statuses IS '状态矩阵';
COMMENT ON COLUMN array_samples.uuids IS '唯一标识列表';
COMMENT ON COLUMN array_samples.data IS '二进制内容';
COMMENT ON COLUMN array_samples.payload IS '文档内容';
COMMENT ON COLUMN array_samples.amount IS '金额';
COMMENT ON COLUMN array_samples.duration IS '时间间隔';
COMMENT ON COLUMN array_samples.moment IS '发生时间';
COMMENT ON COLUMN array_samples.enabled IS '启用状态';

CREATE TABLE common_values (
  id bigint PRIMARY KEY,
  clock time NOT NULL,
  zoned_clock timetz,
  clocks time[][],
  zoned_clocks timetz[],
  documents json[],
  binary_documents jsonb[][],
  binaries bytea[],
  durations interval[][]
);

COMMENT ON TABLE common_values IS '常用类型样本表';
COMMENT ON COLUMN common_values.clock IS '时刻';
COMMENT ON COLUMN common_values.zoned_clock IS '偏移时刻';
COMMENT ON COLUMN common_values.clocks IS '时刻矩阵';
COMMENT ON COLUMN common_values.zoned_clocks IS '偏移时刻列表';
COMMENT ON COLUMN common_values.documents IS '文档列表';
COMMENT ON COLUMN common_values.binary_documents IS '文档矩阵';
COMMENT ON COLUMN common_values.binaries IS '二进制列表';
COMMENT ON COLUMN common_values.durations IS '时间间隔矩阵';
