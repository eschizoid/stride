# ── a test seam's base, judged before anything is sent ──────────────────
#
# A seam is an environment variable that points a client at another base,
# such as a loopback mock. It is honoured only for the API's own origins or
# loopback, so a typo or a copied command line cannot send a secret or the
# athlete's place to any other host. A seam that names another host is
# refused, never replaced by the real API: falling back would let a
# misconfigured test reach the real service. Client.at! is where a refusal
# stops a request, so a refused seam sends nothing.
Seam :: [].{
	Judged : [Unset, Allowed(Str), Refused]

	# Unset when the variable is absent or empty, Allowed when `allowed`
	# admits the base it names, Refused when it names any other host.
	judge : Str, (Str -> Bool) -> Judged
	judge = |raw, allowed|
		if Str.is_empty(Str.trim(raw)) {
			Unset
		} else if allowed(raw) {
			Allowed(raw)
		} else {
			Refused
		}

	# The loopback origins a seam may name, over http, since a mock on the
	# athlete's own machine has no certificate.
	loopback_origins : List(Str)
	loopback_origins = ["http://localhost", "http://127.0.0.1", "http://[::1]"]

	# whether a base is loopback, by the exact-host test `host_ok` states
	loopback : Str -> Bool
	loopback = |b| List.any(loopback_origins, |o| host_ok(b, o))

	# whether a base is one of `origins` or loopback
	admits : List(Str), Str -> Bool
	admits = |origins, b| List.any(origins, |o| host_ok(b, o)) or loopback(b)

	# the base a judged seam yields: the real one when unset, the named one
	# when allowed, and `refused_base` when refused
	base : Judged, Str -> Str
	base = |judged, real|
		match judged {
			Unset => real
			Allowed(b) => b
			Refused => refused_base
		}

	# the base a refused seam yields: a loopback port nothing listens on, so a
	# request built from it before the refusal is seen can reach nothing
	refused_base : Str
	refused_base = "http://127.0.0.1:9"

	# what a refused seam says, naming the variable and whose hosts it admits
	refusal : Str, Str -> Str
	refusal = |name, service| "${name} names a host other than ${service} or loopback, so nothing was sent; unset it (it is a test seam)"

	# b is exactly `hp` (scheme+host), or `hp` + a '/path', or `hp:` + a strictly numeric
	# port (then optional '/path'). The numeric-port rule blocks the userinfo bypass
	# `http://localhost:8799@attacker.tld` — it starts with `http://localhost:`, but a URL
	# parser reads `localhost:8799` as credentials and `attacker.tld` as the real host.
	# Exactness also blocks the `localhost.attacker.tld` subdomain trick.
	# A base carrying a query or a fragment is refused: a client appends its
	# own path to the base, which would land inside the query or fragment.
	host_ok : Str, Str -> Bool
	host_ok = |b, hp|
		if (Str.contains(b, "?") or Str.contains(b, "#"))
			False
		else if (b == hp)
			True
		else if (Str.starts_with(b, "${hp}/"))
			True
		else if (Str.starts_with(b, "${hp}:"))
			numeric_port(drop_n(Str.to_utf8(b), List.len(Str.to_utf8(hp)) + 1))
		else
			False

	# drop the first n bytes
	drop_n : List(U8), U64 -> List(U8)
	drop_n = |xs, n|
		if (n == 0)
			xs
		else
			match xs {
				[] => []
				[_, .. as rest] => drop_n(rest, n - 1)
			}

	# the bytes after `host:` must be a non-empty run of ASCII digits (48-57) ending at
	# end-of-string or a '/' path. Anything else — '@', a letter, '\' — is rejected, so an
	# authority a URL parser would resolve to a different host can't slip through.
	numeric_port : List(U8) -> Bool
	numeric_port = |bytes|
		match bytes {
			[] => False
			[c, .. as rest] =>
				if (c >= 48 and c <= 57)
					port_tail(rest)
				else
					False
		}

	port_tail : List(U8) -> Bool
	port_tail = |bytes|
		match bytes {
			[] => True
			[c, .. as rest] =>
				if (c == 47)
					True
				else if (c >= 48 and c <= 57)
					port_tail(rest)
				else
					False
		}
}

real : Str -> Bool
real = |b| Seam.admits(["https://api.example.org"], b)

# an unset or blank seam is Unset; an admitted base is Allowed as named; any
# other host is Refused
expect Seam.judge("", real) == Unset and Seam.judge("  ", real) == Unset
expect Seam.judge("http://127.0.0.1:8781", real) == Allowed("http://127.0.0.1:8781")
expect Seam.judge("https://api.example.org", real) == Allowed("https://api.example.org")
expect Seam.judge("http://evil.example", real) == Refused and Seam.judge("https://api.example.org.evil.example", real) == Refused

# the base each judgement yields, the refused one a loopback port that is
# itself loopback, so even a request built from it stays on the machine
expect Seam.base(Unset, "https://api.example.org") == "https://api.example.org" and Seam.base(Allowed("http://localhost:1"), "x") == "http://localhost:1"
expect Seam.base(Refused, "https://api.example.org") == Seam.refused_base and Seam.loopback(Seam.refused_base)

# loopback over http, by exact host, in each of its three spellings
expect Seam.loopback("http://localhost") and Seam.loopback("http://127.0.0.1:8799") and Seam.loopback("http://localhost/mock")
expect Seam.loopback("http://[::1]") and Seam.loopback("http://[::1]:8781") and Seam.loopback("http://[::1]/mock")
expect !(Seam.loopback("http://[::1]:8781@attacker.tld")) and !(Seam.loopback("http://[::1]@attacker.tld")) and !(Seam.loopback("http://[::1].attacker.tld")) and !(Seam.loopback("http://[::2]:8781"))
expect !(Seam.loopback("https://localhost")) and !(Seam.loopback("http://localhost.attacker.tld")) and !(Seam.loopback("http://127.0.0.1.attacker.tld"))

# the userinfo bypass, `host:port@realhost`, and ports that are not numbers
expect !(Seam.loopback("http://localhost:8799@attacker.tld")) and !(Seam.loopback("http://127.0.0.1:8799@attacker.tld"))
expect !(Seam.loopback("http://localhost:@attacker.tld")) and !(Seam.loopback("http://localhost:8x")) and !(Seam.loopback("http://localhost:"))
expect Seam.loopback("http://localhost:8799/mock/v3")

# a real origin keeps its scheme: cleartext to it is refused
expect Seam.admits(["https://api.example.org"], "https://api.example.org:443") and !(Seam.admits(["https://api.example.org"], "http://api.example.org"))
expect !(Seam.admits(["https://api.example.org"], "")) and !(Seam.admits(["https://api.example.org"], "ftp://x"))

expect Seam.refusal("STRIDE_X_BASE", "Example") == "STRIDE_X_BASE names a host other than Example or loopback, so nothing was sent; unset it (it is a test seam)"

# a query or a fragment is refused, a path is not
expect !(Seam.loopback("http://localhost:8781/?x=1")) and !(Seam.loopback("http://localhost:8781?x=1")) and !(Seam.loopback("http://127.0.0.1/#frag")) and !(Seam.admits(["https://api.example.org"], "https://api.example.org/?x=1"))
expect Seam.judge("http://localhost:8781/?x=1", real) == Refused and Seam.loopback("http://localhost:8781/mock/v3")
