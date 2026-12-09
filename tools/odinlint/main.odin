package main

import "core:os"

import "src:cli"
import "src:spall"

VERSION :: #config(VERSION, "dev")

main :: proc() {
	os.exit(run())
}

// spall.thread defers its end to the scope, which os.exit in the same scope would skip.
run :: proc() -> int {
	spall.thread("main")
	return cli.odinlint_main(os.args[1:], VERSION)
}
