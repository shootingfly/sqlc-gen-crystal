.PHONY: build generate test integration integration-mysql integration-sqlite check benchmark benchmark-runtime clean

build:
	mkdir -p bin
	crystal build src/cli.cr -o bin/crsql

generate: build
	bin/crsql generate

test: build
	crystal spec spec/unit spec/cli

integration: generate
	crystal spec spec/integration

integration-mysql: generate
	crystal spec spec/mysql

integration-sqlite: generate
	crystal spec spec/sqlite

check: test
	crystal tool format --check src spec benchmarks examples/postgresql examples/mysql examples/sqlite
	bin/crsql check

benchmark:
	mkdir -p bin
	crystal build benchmarks/generator.cr --release -o bin/crsql-benchmark
	bin/crsql-benchmark
	crystal build benchmarks/type_mapping.cr --release -o bin/crsql-type-mapping-benchmark
	bin/crsql-type-mapping-benchmark

benchmark-runtime:
	mkdir -p bin
	crystal build benchmarks/mysql_runtime.cr --release -o bin/crsql-mysql-runtime-benchmark
	bin/crsql-mysql-runtime-benchmark
	crystal build benchmarks/sqlite_runtime.cr --release -o bin/crsql-sqlite-runtime-benchmark
	bin/crsql-sqlite-runtime-benchmark
	crystal build benchmarks/mysql_commands.cr --release -o bin/crsql-mysql-command-benchmark
	bin/crsql-mysql-command-benchmark
	crystal build benchmarks/list_parameters.cr --release -o bin/crsql-list-parameters-benchmark
	bin/crsql-list-parameters-benchmark
	crystal build benchmarks/postgresql_copy.cr --release -o bin/crsql-postgresql-copy-benchmark
	bin/crsql-postgresql-copy-benchmark

clean:
	rm -f bin/crsql bin/crsql-benchmark bin/crsql-type-mapping-benchmark bin/crsql-mysql-runtime-benchmark bin/crsql-sqlite-runtime-benchmark bin/crsql-mysql-command-benchmark bin/crsql-list-parameters-benchmark bin/crsql-postgresql-copy-benchmark
