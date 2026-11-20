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
