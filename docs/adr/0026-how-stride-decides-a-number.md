# 0026. How stride decides a number

Accepted 2026-12-10. Applies to every scored or derived number the engine stores or shows,
and to every change to one.

## Context

Stride turns training data into numbers an athlete and a coach act on: load, thresholds,
bests, fitness, fatigue and form, the intensity split, detected intervals. A number that
looks measured and is not misleads both of them more than a missing number does, because
nothing on the screen tells them to doubt it.

The data behind those numbers varies by athlete. One records power, another heart rate
only, another a phone's GPS and nothing else; one sport has an established scoring method
and another has none. Two shortcuts follow from that variety, and both produce numbers
that look measured and are not. The first is to fill a gap with whatever signal happens to
be available, such as a ride's speed when it has no power, or one sport's heart-rate zones
for another sport. The second is to check a change against the one history at hand, so a
rule that holds for one athlete's data ships broken for an athlete whose data has a
different shape.

## Decision

1. **Science or the best approximation.** Every number is computed by the published method
   for its sport where the data for that method exists. Where it does not, the number is
   the best approximation that the published science and the athlete's own data support,
   and it carries its own `load_model` (or equivalent provenance) and a confidence that
   says it is an approximation. A default, a population figure, or a substitute signal
   chosen because it is available is not an approximation of this kind, and stride does
   not use one. A number with neither the data for the method nor grounds for an
   approximation is reported as absent (ADR 0009), never as zero.
2. **One source per value.** A value is read from one defined source. Stride does not try
   one field and fall back to another when the first is missing: a missing source is
   reported as missing, and the absence follows ADR 0009.
3. **Every athlete level and data shape.** A change to how a number is computed holds for
   every level of athlete and every shape of data, not only for the history it was
   developed against. It is checked on a beginner who never trains hard (the `beginner`
   shape), an intermediate athlete and a trained one, on every fake-athlete shape that
   `tools/fake-athletes.sh` builds, and on a copy of real data, and its pull request
   records the before and after for each level and each shape. Its tests cover the edge
   cases that distinguish them (no hard session, no power and no heart rate, the first
   sessions of a history, sparse data), not only the common case.
4. **Missing data is synthesized, not waited for.** When no available history contains a
   case a change depends on (a pool swim, a hilly run, a row on the water), the
   fake-athlete generator produces it in the shape the source returns it, and each
   assumption about that shape is written beside the generator with its source (the API
   reference, a device's documentation). Real data, when it arrives, confirms or corrects
   the assumption.

## Consequences

- A change that alters a stored number states which of the two it is, the published
  method or an approximation, and cites its source in the ADR that governs the number.
- Load models that are approximations (for example the per-sport median fill recorded in
  ADR 0003) are labelled as such, carry low confidence, and do not feed thresholds or
  bests.
- The fake-athlete shapes grow whenever a sport or a data shape is missing from them, so
  the checks in point 3 keep covering what athletes actually record.
- A sport with no published method and no grounds for an approximation is unscored and
  says so, rather than scored by a borrowed rule.
