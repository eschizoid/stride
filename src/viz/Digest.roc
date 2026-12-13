Digest :: [].{
	# ── HMAC-SHA256 over the compiler's SHA-256 ─────────────────────────────
	# The window proves the coach terminal's helper holds the window's token
	# before it sends the token or a keystroke (ADR 0027): it sends a fresh
	# nonce, and the helper answers with HMAC-SHA256 of the nonce's
	# characters keyed by the token's characters, as lowercase hexadecimal
	# (term/src/protocol.zig, challengeAnswer). SHA-256 is the compiler's
	# builtin `Crypto.SHA256`, and HMAC is RFC 2104's over it; the expects
	# below hold the hash to FIPS 180-4's examples and the HMAC to RFC 4231's
	# test vectors.

	# the 32-byte SHA-256 digest of a message
	digest : List(U8) -> List(U8)
	digest = |msg| Crypto.SHA256.hash(msg).to_bytes()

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
expect Digest.hex(Digest.digest(Str.to_utf8("abc"))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
expect Digest.hex(Digest.digest([])) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
expect Digest.hex(Digest.digest(Str.to_utf8("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"

# RFC 4231's test cases 1, 2 and 3, a key and a message shorter than a
# block; 6 and 7, a key longer than a block, hashed first. Case 2 is the
# vector the helper's own test answers.
expect Digest.hex(Digest.hmac(List.repeat(0x0b, 20), Str.to_utf8("Hi There"))) == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
expect Digest.hex(Digest.hmac(Str.to_utf8("Jefe"), Str.to_utf8("what do ya want for nothing?"))) == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
expect Digest.hex(Digest.hmac(List.repeat(0xaa, 20), List.repeat(0xdd, 50))) == "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"
expect Digest.hex(Digest.hmac(List.repeat(0xaa, 131), Str.to_utf8("Test Using Larger Than Block-Size Key - Hash Key First"))) == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"
expect Digest.hex(Digest.hmac(List.repeat(0xaa, 131), Str.to_utf8("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm."))) == "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2"

# the hexadecimal is the builtin's own
expect Digest.hex(Digest.digest(Str.to_utf8("abc"))) == Crypto.SHA256.hash(Str.to_utf8("abc")).to_hex()
