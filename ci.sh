#!/usr/bin/env bash

if [[ -z "$OLS_VERSION" ]]; then
	export OLS_VERSION="nightly-$(date -u '+%Y-%m-%d')-$(git rev-parse --short HEAD)"
fi

export PATH=$PATH:$PWD/Odin

if [[ $1 == "CI" ]]
then
    shift

	echo "Running OLS tests (./build.sh test)"
	./build.sh test "$@"

    if ([ $? -ne 0 ])
    then
        echo "Ols tests failed"
        exit 1
    fi

    tools/odinfmt/tests.sh

    if ([ $? -ne 0 ])
    then
        echo "Odinfmt tests failed"
        exit 1
    fi
fi

echo "Building ols (./build.sh release)"
./build.sh release "$@"

echo "Building odinfmt (./odinfmt.sh)"
./odinfmt.sh "$@"

# rols: build odinlint and fail the build on lint codes that must never appear in the server
echo "Building odinlint (./odinlint.sh)"
./odinlint.sh "$@"

if ! lint_output=$(OLS_BUILTIN_FOLDER="$PWD/builtin" ./odinlint lint src/server --exit-zero --error range-map-lookup); then
	echo "Self-lint gate failed"
	echo "$lint_output" | grep range-map-lookup || echo "$lint_output"
	exit 1
fi
