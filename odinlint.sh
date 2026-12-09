#!/usr/bin/env bash

if [[ -z "$OLS_VERSION" ]]; then
	OLS_VERSION="dev-$(date -u '+%Y-%m-%d')-$(git rev-parse --short HEAD)"
fi

if [[ $1 == "debug" ]]
then
	shift

	odin build tools/odinlint/main.odin -file -show-timings -collection:src=src -out:odinlint -no-bounds-check -o:none -debug -define:VERSION=$OLS_VERSION-debug "$@"
	exit 0
fi

odin build tools/odinlint/main.odin -file -show-timings -collection:src=src -out:odinlint -no-bounds-check -o:speed -define:VERSION=$OLS_VERSION "$@"
