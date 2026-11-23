.PHONY: build generate test integration check clean

build:
	mkdir -p bin
	crystal build src/cli.cr -o bin/crsql

generate: build
	bin/crsql generate

test: build
	crystal spec spec/unit spec/cli

integration: generate
	crystal spec spec/integration

check: test
	crystal tool format --check src spec examples/postgresql
	bin/crsql check

clean:
	rm -f bin/crsql
