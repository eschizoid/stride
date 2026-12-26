# ── JSON Schema (subset) validator, in jq ────────────────────────────────
#
# Validates each instance on its input against one schema and prints a line
# per violation; prints nothing when every instance conforms. The supported
# subset is exactly what stride's contract uses: "type" (object/array/string/
# number/integer/boolean), "properties", "required", "items", "enum", "title"
# (read below as the violation path's prefix), and "additionalKeys" (our own
# knob: when false, keys outside "properties" are reported, which is how a
# payload that GREW without a schema update gets caught).
#
# Run it as `jq -n -r --slurpfile schema <schema> -f tools/validate.jq [file]`.
# The program reads its input itself, so an input holding no JSON value (a
# command that printed nothing, or crashed before printing) is a violation:
# jq runs a program once per input, and over an empty input a program that
# read `.` would never run and print nothing, the same as a conforming payload.
# Without -n, jq takes the first value as `.`, which this program never reads,
# so every payload is reported missing and such a caller cannot pass.
#
# Deliberately NOT a general validator: no $ref, allOf/anyOf, patterns, or
# numeric bounds. A schema using them would silently pass those keywords, so
# `just schema-check` also asserts that every schema file sticks to the subset.

def typeof_ok($want): . as $v
  | if $want == "integer" then ($v | type) == "number" and ($v | floor) == $v
    elif $want == "number" then ($v | type) == "number"
    else ($v | type) == $want
    end;

def validate($schema; $path):
  . as $inst
  | [
      # type
      (if ($schema | has("type")) and ($inst | typeof_ok($schema.type) | not)
       then "\($path): expected \($schema.type), got \($inst | type)"
       else empty end),

      # enum
      (if ($schema | has("enum")) and ([$inst] - $schema.enum | length) > 0
       then "\($path): value \($inst | tojson) not in enum \($schema.enum | tojson)"
       else empty end),

      # required keys
      (if ($schema | has("required")) and ($inst | type) == "object"
       then ($schema.required[] as $k | select(($inst | has($k)) | not) | "\($path): missing required key \"\($k)\"")
       else empty end),

      # unexpected keys (contract drift: payload grew, schema did not)
      (if ($schema.additionalKeys? == false) and ($inst | type) == "object"
       then (($schema.properties // {}) as $props | $inst | keys[] as $k
             | select(($props | has($k)) | not)
             | "\($path): key \"\($k)\" is absent from the schema")
       else empty end),

      # recurse into known properties
      (if ($schema | has("properties")) and ($inst | type) == "object"
       then ($schema.properties | keys[]) as $k
            | select($inst | has($k))
            | ($inst[$k] | validate($schema.properties[$k]; "\($path).\($k)"))
       else empty end),

      # recurse into array items
      (if ($schema | has("items")) and ($inst | type) == "array"
       then range(0; $inst | length) as $i
            | ($inst[$i] | validate($schema.items; "\($path)[\($i)]"))
       else empty end)
    ][];

$schema[0] as $s
| ($s.title // "payload") as $path
| [inputs] as $payloads
| if ($payloads | length) == 0
  then "\($path): no payload to validate: the input held no JSON value, or validate.jq ran without -n"
  else $payloads[] | validate($s; $path)
  end
