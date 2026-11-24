.PHONY: build generate test integration integration-mysql integration-sqlite check clean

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
	crystal tool format --check src spec examples/postgresql examples/mysql examples/sqlite
	bin/crsql check

clean:
	rm -f bin/crsql
