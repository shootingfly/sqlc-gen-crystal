.PHONY: build generate test integration integration-mysql check clean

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

check: test
	crystal tool format --check src spec examples/postgresql examples/mysql
	bin/crsql check

clean:
	rm -f bin/crsql
