import http.Request
import http.Response
import Seam

# ── a request, sent through the platform's own send function ─────────────
#
# This package names no platform, so it cannot send anything by itself. An
# app hands its send function in: the engine `|req| Http.send!(req, {})`
# (basic-cli), the window `|req| acc.io.http().send!(req)` (roc-ray). The
# request and response types are roc-lang/http's, which both platforms use,
# so one function serves both apps; what the platform's errors are passes
# through untouched as `e`.
Client :: [].{
	# a GET with no body
	get : Str -> Request
	get = |uri| Request.from_method(GET).with_uri(uri)

	# One request at the base a seam judged: the real base when it is unset,
	# the named one when allowed. A refused seam returns Refused and calls
	# nothing, so no request leaves for a host the seam does not admit.
	at! : (Request => Try(Response, e)), Seam.Judged, Str, (Str -> Request) => Try(Response, [Refused, Send(e)])
	at! = |send!, judged, real, build|
		match judged {
			Refused => Err(Refused)
			_ => send!(build(Seam.base(judged, real))).map_err(|e| Send(e))
		}

	# one GET through the platform's send function
	get! : (Request => Try(Response, e)), Str => Try(Response, e)
	get! = |send!, uri| send!(get(uri))

	# an answer's headers as `Name: value` lines, as Headers reads them
	header_lines : Response -> List(Str)
	header_lines = |resp| List.map(Response.headers(resp), |h| h.to_str())

	# What a transport failure was, in words for an error message: the
	# platform's own text when it gave one, else the failure's tag.
	detail = |e|
		match e {
			Other(bytes) => Str.from_utf8_lossy(bytes)
			other => Str.inspect(other)
		}

	# The timeout a seam value asks for, which can only shorten `default`:
	# a whole number of milliseconds above zero and below it is taken,
	# anything else is `default`, so a test reaches a timeout arm quickly
	# and nothing can make a request wait longer.
	shortened : Str, U64 -> U64
	shortened = |v, default|
		match U64.from_str(Str.trim(v)) {
			Ok(ms) if ms > 0 and ms < default => ms
			_ => default
		}
}

expect Client.get("http://127.0.0.1:1/x").uri() == "http://127.0.0.1:1/x" and Client.get("u").body() == [] and Client.get("u").timeout() == NoTimeout
expect Client.detail(Other(Str.to_utf8("client error (Connect)"))) == "client error (Connect)" and Client.detail(Timeout) == "Timeout"
expect Client.shortened("300", 10000) == 300 and Client.shortened(" 9999 ", 10000) == 9999
expect Client.shortened("10000", 10000) == 10000 and Client.shortened("60000", 10000) == 10000 and Client.shortened("0", 10000) == 10000 and Client.shortened("soon", 10000) == 10000
