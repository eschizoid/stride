# ── what an answer's status says ─────────────────────────────────────────
Status :: [].{
	# a 2xx: the request was received, understood and accepted
	success : U16 -> Bool
	success = |s| s >= 200 and s < 300

	# an answer's body as text for an error message, or a placeholder when
	# the bytes are not UTF-8
	body_text : List(U8) -> Str
	body_text = |body| (Str.from_utf8(body)).ok_or("<non-utf8 body>")
}

expect Status.success(200) and Status.success(204) and Status.success(299)
expect !(Status.success(199)) and !(Status.success(300)) and !(Status.success(404)) and !(Status.success(429)) and !(Status.success(500))
expect Status.body_text(Str.to_utf8("nope")) == "nope" and Status.body_text([0xff, 0xfe]) == "<non-utf8 body>"
