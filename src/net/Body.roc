# ── an answer's body, decoded ────────────────────────────────────────────
#
# Neither function is annotated: the builtin JSON decoder picks its parser
# from the type the caller asks for, and an annotation here would have to
# name that method on a type variable. Each caller annotates what it wants.
Body :: [].{
	# JSON text as the value the caller's annotation names
	parse = |text| Json.parse(text).map_err(|_| NotJson)

	# a UTF-8 JSON body as the value the caller's annotation names
	json = |bytes|
		match Str.from_utf8(bytes) {
			Err(_) => Err(NotUtf8)
			Ok(text) => parse(text)
		}
}

expect {
	got : Try({ a : Str, n : I64 }, _)
	got = Body.json(Str.to_utf8("{\"a\":\"x\",\"n\":1,\"extra\":true}"))
	got == Ok({ a: "x", n: 1 })
}
expect {
	got : Try({ a : Str }, _)
	got = Body.json([0xff, 0x7b])
	got == Err(NotUtf8)
}
expect {
	got : Try({ a : Str }, _)
	got = Body.parse("<html>bad gateway</html>")
	got == Err(NotJson)
}
