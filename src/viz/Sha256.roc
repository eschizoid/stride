Sha256 :: [].{
	# ── SHA-256 and HMAC-SHA256, pure ──────────────────────────────────────
	# The window proves the coach terminal's helper holds the window's token
	# before it sends the token or a keystroke (ADR 0027): it sends a fresh
	# nonce, and the helper answers with HMAC-SHA256 of the nonce's
	# characters keyed by the token's characters, as lowercase hexadecimal
	# (term/src/protocol.zig, challengeAnswer). SHA-256 is FIPS 180-4's and
	# HMAC is RFC 2104's over it; the expects below hold both to their
	# published test vectors.
	#
	# The words are U32. Roc's U32 has no shift, so a shift right by n is a
	# division by 2^n and a shift left a wrapping multiplication by 2^n.

	# 2^0 to 2^31
	pows : List(U32)
	pows = List.fold(List.repeat(0.U8, 31), [1.U32], |acc, _| List.append(acc, ((List.last(acc)) ?? 1).times_wrap(2)))

	pow2 : U8 -> U32
	pow2 = |n| (List.get(pows, U8.to_u64(n))) ?? 1

	shr : U32, U8 -> U32
	shr = |x, n| x // pow2(n)

	rotr : U32, U8 -> U32
	rotr = |x, n| shr(x, n).bitwise_or(x.times_wrap(pow2(32 - n)))

	# a to b - 1
	span : U64, U64 -> List(U64)
	span = |a, b| List.map_with_index(List.repeat(0.U8, b - a), |_, i| a + i)

	# the first 32 bits of the fractional parts of the cube roots of the
	# first 64 primes
	k : List(U32)
	k = [
		0x428a2f98,
		0x71374491,
		0xb5c0fbcf,
		0xe9b5dba5,
		0x3956c25b,
		0x59f111f1,
		0x923f82a4,
		0xab1c5ed5,
		0xd807aa98,
		0x12835b01,
		0x243185be,
		0x550c7dc3,
		0x72be5d74,
		0x80deb1fe,
		0x9bdc06a7,
		0xc19bf174,
		0xe49b69c1,
		0xefbe4786,
		0x0fc19dc6,
		0x240ca1cc,
		0x2de92c6f,
		0x4a7484aa,
		0x5cb0a9dc,
		0x76f988da,
		0x983e5152,
		0xa831c66d,
		0xb00327c8,
		0xbf597fc7,
		0xc6e00bf3,
		0xd5a79147,
		0x06ca6351,
		0x14292967,
		0x27b70a85,
		0x2e1b2138,
		0x4d2c6dfc,
		0x53380d13,
		0x650a7354,
		0x766a0abb,
		0x81c2c92e,
		0x92722c85,
		0xa2bfe8a1,
		0xa81a664b,
		0xc24b8b70,
		0xc76c51a3,
		0xd192e819,
		0xd6990624,
		0xf40e3585,
		0x106aa070,
		0x19a4c116,
		0x1e376c08,
		0x2748774c,
		0x34b0bcb5,
		0x391c0cb3,
		0x4ed8aa4a,
		0x5b9cca4f,
		0x682e6ff3,
		0x748f82ee,
		0x78a5636f,
		0x84c87814,
		0x8cc70208,
		0x90befffa,
		0xa4506ceb,
		0xbef9a3f7,
		0xc67178f2,
	]

	# the first 32 bits of the fractional parts of the square roots of the
	# first 8 primes
	h0 : List(U32)
	h0 = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]

	word : List(U8), U64 -> U32
	word = |bytes, at| {
		b = |i| U8.to_u32((List.get(bytes, at + i)) ?? 0)
		b(0).times_wrap(0x1000000).bitwise_or(b(1).times_wrap(0x10000)).bitwise_or(b(2).times_wrap(0x100)).bitwise_or(b(3))
	}

	be_bytes : U32 -> List(U8)
	be_bytes = |w| [U32.to_u8_wrap(shr(w, 24)), U32.to_u8_wrap(shr(w, 16)), U32.to_u8_wrap(shr(w, 8)), U32.to_u8_wrap(w)]

	# the message, a one bit, zeros to 56 bytes past a block boundary, and
	# the message's length in bits as a big-endian 64-bit number
	padded : List(U8) -> List(U8)
	padded = |msg| {
		n = List.len(msg)
		zeros = (120 - (n + 1) % 64) % 64
		bits = n * 8
		len_bytes = List.map([7.U64, 6, 5, 4, 3, 2, 1, 0], |i| U64.to_u8_wrap(bits // List.fold(List.repeat(0.U8, i), 1.U64, |a, _| a * 256)))
		List.concat(List.concat(List.append(msg, 0x80), List.repeat(0.U8, zeros)), len_bytes)
	}

	# one 64-byte block folded into the eight state words
	block : List(U32), List(U8) -> List(U32)
	block = |state, chunk| {
		var $w = List.map([0.U64, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15], |i| word(chunk, i * 4))
		for t in span(16, 64) {
			w15 = (List.get($w, t - 15)) ?? 0
			w2 = (List.get($w, t - 2)) ?? 0
			s0 = rotr(w15, 7).bitwise_xor(rotr(w15, 18)).bitwise_xor(shr(w15, 3))
			s1 = rotr(w2, 17).bitwise_xor(rotr(w2, 19)).bitwise_xor(shr(w2, 10))
			$w = List.append($w, ((List.get($w, t - 16)) ?? 0).plus_wrap(s0).plus_wrap((List.get($w, t - 7)) ?? 0).plus_wrap(s1))
		}
		st = |i| (List.get(state, i)) ?? 0
		var $a = st(0)
		var $b = st(1)
		var $c = st(2)
		var $d = st(3)
		var $e = st(4)
		var $f = st(5)
		var $g = st(6)
		var $h = st(7)
		for t in span(0, 64) {
			big1 = rotr($e, 6).bitwise_xor(rotr($e, 11)).bitwise_xor(rotr($e, 25))
			ch = $e.bitwise_and($f).bitwise_xor($e.bitwise_not().bitwise_and($g))
			t1 = $h.plus_wrap(big1).plus_wrap(ch).plus_wrap((List.get(k, t)) ?? 0).plus_wrap((List.get($w, t)) ?? 0)
			big0 = rotr($a, 2).bitwise_xor(rotr($a, 13)).bitwise_xor(rotr($a, 22))
			maj = $a.bitwise_and($b).bitwise_xor($a.bitwise_and($c)).bitwise_xor($b.bitwise_and($c))
			t2 = big0.plus_wrap(maj)
			$h = $g
			$g = $f
			$f = $e
			$e = $d.plus_wrap(t1)
			$d = $c
			$c = $b
			$b = $a
			$a = t1.plus_wrap(t2)
		}
		List.map2(state, [$a, $b, $c, $d, $e, $f, $g, $h], |x, y| x.plus_wrap(y))
	}

	# the 32-byte digest of a message
	digest : List(U8) -> List(U8)
	digest = |msg| List.join_map(List.fold(List.chunks_of(padded(msg), 64), h0, block), be_bytes)

	# HMAC-SHA256 of a message under a key: a key longer than the 64-byte
	# block is hashed first, and a shorter one is padded with zeros
	hmac : List(U8), List(U8) -> List(U8)
	hmac = |key, msg| {
		short = if (List.len(key) > 64) digest(key) else key
		full = List.concat(short, List.repeat(0.U8, 64 - List.len(short)))
		inner = digest(List.concat(List.map(full, |b| b.bitwise_xor(0x36)), msg))
		digest(List.concat(List.map(full, |b| b.bitwise_xor(0x5c)), inner))
	}

	hex_digits : List(U8)
	hex_digits = Str.to_utf8("0123456789abcdef")

	# bytes as lowercase hexadecimal
	hex : List(U8) -> Str
	hex = |bytes| Str.from_utf8_lossy(List.join_map(bytes, |b| [(List.get(hex_digits, U8.to_u64(b // 16))) ?? '0', (List.get(hex_digits, U8.to_u64(b % 16))) ?? '0']))
}

# FIPS 180-4's examples: one block, the empty message, and a message whose
# padding needs a second block
expect Sha256.hex(Sha256.digest(Str.to_utf8("abc"))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
expect Sha256.hex(Sha256.digest([])) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
expect Sha256.hex(Sha256.digest(Str.to_utf8("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"

# RFC 4231's test cases 1, 2 and 3, a key and a message shorter than a
# block; 6 and 7, a key longer than a block, hashed first. Case 2 is the
# vector the helper's own test answers.
expect Sha256.hex(Sha256.hmac(List.repeat(0x0b, 20), Str.to_utf8("Hi There"))) == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
expect Sha256.hex(Sha256.hmac(Str.to_utf8("Jefe"), Str.to_utf8("what do ya want for nothing?"))) == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
expect Sha256.hex(Sha256.hmac(List.repeat(0xaa, 20), List.repeat(0xdd, 50))) == "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"
expect Sha256.hex(Sha256.hmac(List.repeat(0xaa, 131), Str.to_utf8("Test Using Larger Than Block-Size Key - Hash Key First"))) == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"
expect Sha256.hex(Sha256.hmac(List.repeat(0xaa, 131), Str.to_utf8("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm."))) == "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2"

# a rotation carries the low bits round to the top
expect Sha256.rotr(1, 1) == 0x80000000 and Sha256.rotr(0x80000000, 31) == 1 and Sha256.shr(0xf0000000, 28) == 15
