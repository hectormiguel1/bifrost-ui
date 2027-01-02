#+test
#+build !js
package core

import "core:strings"
import "core:testing"

// The lowered needle must find what contains_fold finds, including the first-byte shortcut and past the buffer.
@(test)
fold_contains_matches_contains_fold :: proc(t: ^testing.T) {
	long := strings.repeat("ab", 70) // past the needle buffer
	defer delete(long)
	hays := []string{"", "Disk full", "disk FULL!", "xdisk", "dis", "\u00c4\u00d6 disk", "@[`{}", "a\x7fA", "ABABAB"}
	needles := []string{"", "disk", "DISK", "full", "k f", "@[", "`{", "zz", "disk full!", "a", "ab", long}
	for h in hays {
		for nd in needles {
			f: Fold_Needle
			fold_set(&f, nd)
			testing.expectf(t, fold_contains(h, &f) == contains_fold(h, nd), "%q in %q", nd, h)
		}
	}
}

// ASCII folding written out per byte, as the reference for the differential test below.
@(private = "file")
ref_lower :: proc(b: u8) -> u8 {
	return b | 0x20 if b >= 'A' && b <= 'Z' else b
}

@(private = "file")
ref_contains :: proc(s, nd: string) -> bool {
	outer: for i in 0 ..= len(s) - len(nd) {
		for j in 0 ..< len(nd) {
			if ref_lower(s[i + j]) != ref_lower(nd[j]) do continue outer
		}
		return true
	}
	return false
}

@(private = "file")
fold_check :: proc(t: ^testing.T, hay, nd: string) {
	f: Fold_Needle
	fold_set(&f, nd)
	testing.expectf(t, fold_contains(hay, &f) == ref_contains(hay, nd), "%q in %q", nd, hay)
}

// Every byte value, in both cases, as a needle and between other bytes; then needles of every length
// up to 40 cut from the bytes at every third start, with a prefix before each so the match ends the
// haystack. Needles past the 128-byte buffer take the contains_fold path.
@(test)
fold_contains_agrees_with_a_plain_fold_scan :: proc(t: ^testing.T) {
	all, other: [256]u8
	for i in 0 ..< 256 {
		all[i] = u8(i)
		other[i] = (u8(i) ~ 0x20) if ref_lower(u8(i)) >= 'a' && ref_lower(u8(i)) <= 'z' else u8(i)
	}
	hay, flip := string(all[:]), string(other[:])
	for i in 0 ..< 256 {
		b := u8(i)
		fold_check(t, string([]u8{b}), string([]u8{b}))
		fold_check(t, string([]u8{'x', b, '@'}), string([]u8{b ~ 0x20}))
		fold_check(t, string([]u8{'[', '`', b}), string([]u8{b}))
	}
	buf: [256]u8
	for start := 0; start < 256; start += 3 {
		for n in 1 ..= 40 {
			if start + n > 256 do break
			for nd in ([2]string{hay[start:start + n], flip[start:start + n]}) {
				fold_check(t, hay, nd)
				fold_check(t, flip, nd)
				for p in ([4]int{0, 1, 3, 17}) {
					copy(buf[:p], hay)
					copy(buf[p:], nd)
					fold_check(t, string(buf[:p + len(nd)]), nd)
				}
			}
		}
	}
	fold_check(t, "", "")
	fold_check(t, hay, "")
	fold_check(t, "", "a")
	fold_check(t, hay, hay[:1])
	fold_check(t, hay, flip[:1])
	// Past the buffer: a needle of 128 bytes, found with a prefix and in a different case, and one of 129.
	fold_check(t, hay[:128], flip[:128])
	copy(buf[:5], hay[:5])
	long := string(buf[:5 + 128])
	copy(buf[5:], hay[:128])
	fold_check(t, long, hay[:128])
	fold_check(t, long, hay[:129])
	fold_check(t, hay[:128], hay[:129])
	fold_check(t, hay[:129], hay[:129])
	fold_check(t, hay[:129], flip[:129])
}
