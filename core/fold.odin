package core

import "base:intrinsics"
import "core:simd"

// Lowered once per search, for ASCII case-insensitive matching. A needle past buf uses contains_fold.
// A byte b matches buf[j] when (b | mask[j]) == buf[j]: mask is 0x20 on a letter, which admits both cases,
// and 0 elsewhere, which admits only the byte itself.
Fold_Needle :: struct {
	raw:    string,
	buf:    [128]u8,
	mask:   [128]u8,
	n:      int,
	// The first and last bytes of buf and mask, splatted for the lane scans. fold_set fills them.
	fm, fv, lm, lv:       #simd[16]u8,
	fm8, fv8, lm8, lv8:   #simd[8]u8,
}

fold_set :: proc(f: ^Fold_Needle, needle: string) {
	f.raw, f.n = needle, len(needle)
	if f.n > len(f.buf) do return
	for i in 0 ..< f.n {
		b := fold_byte(needle[i])
		f.buf[i], f.mask[i] = b, 0x20 if b >= 'a' && b <= 'z' else 0
	}
	if f.n == 0 do return
	fm, fv := f.mask[0], f.buf[0]
	lm, lv := f.mask[f.n - 1], f.buf[f.n - 1]
	f.fm, f.fv = (#simd[16]u8)(fm), (#simd[16]u8)(fv)
	f.lm, f.lv = (#simd[16]u8)(lm), (#simd[16]u8)(lv)
	f.fm8, f.fv8 = (#simd[8]u8)(fm), (#simd[8]u8)(fv)
	f.lm8, f.lv8 = (#simd[8]u8)(lm), (#simd[8]u8)(lv)
}

fold_byte :: proc(b: u8) -> u8 {
	return b + 32 if b >= 'A' && b <= 'Z' else b
}

// Same answer as contains_fold, with the needle already lowered. The first and last bytes are tested
// first, sixteen or eight starts at a time when the string has them, then the middle bytes of each candidate.
fold_contains :: #force_inline proc(s: string, f: ^Fold_Needle) -> bool {
	if f.n > len(f.buf) do return contains_fold(s, f.raw)
	if f.n == 0 do return true
	if f.n > len(s) do return false
	starts := len(s) - f.n + 1
	if starts >= 16 do return fold_scan(s, f, f.fm, f.fv, f.lm, f.lv)
	if starts >= 8 do return fold_scan(s, f, f.fm8, f.fv8, f.lm8, f.lv8)
	last := f.n - 1
	// i < starts, so i and i + last both index inside s.
	#no_bounds_check for i in 0 ..< starts {
		if (s[i] | f.mask[0]) != f.buf[0] || (s[i + last] | f.mask[last]) != f.buf[last] do continue
		if fold_middle(s, i, f) do return true
	}
	return false
}

// Lanes of starts at a time: bit j says the first byte matches at start p + j and the last at p + j + n - 1.
// The final block slides back over the starts already tried, so it stays inside s. The hits are a bit
// mask, so each hit costs one count-trailing-zeros.
@(private) fold_scan :: #force_inline proc(s: string, f: ^Fold_Needle, fm, fv, lm, lv: $V) -> bool {
	w, last := len(fm), f.n - 1
	starts := len(s) - f.n + 1
	base := cast([^]u8)raw_data(s)
	#no_bounds_check for p := 0; p < starts; {
		// The block at q is w starts. Its loads end by q + last + w <= len(s), so they stay inside s.
		q := min(p, starts - w)
		a := intrinsics.unaligned_load(cast(^V)&base[q])
		b := intrinsics.unaligned_load(cast(^V)&base[q + last])
		hits := simd.extract_msbs(simd.lanes_eq(simd.bit_or(a, fm), fv) & simd.lanes_eq(simd.bit_or(b, lm), lv))
		mask: u32
		when size_of(V) == 16 {
			#assert(size_of(hits) == 2)
			mask = u32(transmute(u16)hits)
		} else {
			#assert(size_of(hits) == 1)
			mask = u32(transmute(u8)hits)
		}
		mask &= ~u32(0) << uint(p - q) // the starts before p were tried by the block before
		for mask != 0 {
			j := intrinsics.count_trailing_zeros(mask)
			mask &= mask - 1
			if fold_middle(s, q + int(j), f) do return true
		}
		p = q + w
	}
	return false
}

// The bytes between the first and last, which the lanes do not test. pos + n <= len(s) holds for every caller.
@(private) fold_middle :: #force_inline proc(s: string, pos: int, f: ^Fold_Needle) -> bool {
	#no_bounds_check for j in 1 ..< f.n - 1 {
		if (s[pos + j] | f.mask[j]) != f.buf[j] do return false
	}
	return true
}

// ASCII case-insensitive substring test.
@(private) contains_fold :: proc(s, needle: string) -> bool {
	outer: for i in 0 ..= len(s) - len(needle) {
		for j in 0 ..< len(needle) {
			if fold_byte(s[i + j]) != fold_byte(needle[j]) do continue outer
		}
		return true
	}
	return false
}

// ASCII case-insensitive order: the first differing byte decides, then the shorter string.
fold_compare :: proc(a, b: string) -> int {
	for i in 0 ..< min(len(a), len(b)) {
		x, y := fold_byte(a[i]), fold_byte(b[i])
		if x != y do return -1 if x < y else 1
	}
	return -1 if len(a) < len(b) else int(len(a) > len(b))
}

fold_equal :: proc(a, b: string) -> bool {
	return len(a) == len(b) && fold_compare(a, b) == 0
}
