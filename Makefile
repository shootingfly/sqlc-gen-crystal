.PHONY: build generate test integration check clean

build:
	mkdir -p bin
	crystal build src/cli.cr -o bin/sqlc-gen-crystal

generate: build
	sqlc generate
	crystal tool format examples/postgresql/generated

test:
	crystal spec spec/unit

integration: generate
	crystal spec spec/integration

check: test
	crystal tool format --check src spec examples/postgresql/generated

clean:
	rm -f bin/sqlc-gen-crystal
