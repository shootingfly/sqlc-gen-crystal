.PHONY: build generate test integration integration-mysql integration-sqlite check benchmark clean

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

clean:
	rm -f bin/crsql bin/crsql-benchmark bin/crsql-type-mapping-benchmark
