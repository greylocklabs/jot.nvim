.PHONY: check format lint test

check: lint test

format:
	stylua .

lint:
	stylua --check .
	selene lua plugin tests

test:
	nvim --headless --clean -l tests/run.lua
