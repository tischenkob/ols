// Odin dev-2026-12: `#soa_split` changes the type, so the formatter keeps it, and it counts in the field alignment. An
// `asm` template stays as written.
package odinfmt_test

Particle :: struct {
	#soa_split pos:         Vec3,
	vel:                    Vec3,
	#soa_split col, tint:   [4]u8,
	/* c */ #soa_split acc: Vec3,
	#subtype base:          Base,
	using #soa_split moved: Vec3,
}

Particles :: #soa[dynamic; 64]Particle

call_by_name :: asm(p: cstring) -> (n: uint) [
	p = %rdi,
	n = %rax,
	#align_stack,
] {
	call libc.strlen
	shr   n,   %cl
}
