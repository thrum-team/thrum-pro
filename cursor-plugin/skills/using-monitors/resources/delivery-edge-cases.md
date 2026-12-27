# Monitor Delivery Edge Cases

## Scheduled Job Prefix And Empty-Line Rules

On a scheduled job only these prefixes, at the very start of a line, label the
output, with the colon directly after the word: `ERROR:`, `FATAL:` and `FAIL:`
fail it; `WARN:`, `WARNING:` and `ALERT:` warn. Any other prefix, including
`ALERT-<NAME>:`, `ERROR :`, `INFO:`, `OK:`, `NOT_OK:` and lowercase forms, is
neutral. They are read before any wording in the body, and the highest one
decides the label. Words such as `done`, `ok`, `complete`, `failures` or
`error` neither drop nor relabel a line, and `WARN: batch not complete` stays a
warning. `--notify-on-success` adds the generic `[OK]` only for a run in which
nothing matched; an empty matched line counts as a match and is announced as
`[matched N empty line(s)]`.

## Message-Body Limit, Retention Budget And Omission Markers

The whole message, including its label and framing, never exceeds the daemon's
configured message-body limit. Matched lines are sent whole while they fit both
budgets: the in-memory retention budget (each line costs its bytes plus a small
fixed overhead, so a line close to the limit, or many short lines, can be cut
or omitted earlier than their plain total would suggest) and the final rendered
message including its label. Lines that do not fit are replaced by
`[N more matched lines omitted]`, and a first line that does not fit is cut and
marked.

The limit is never below 1024 bytes (the configuration floor), enough for the
framing and an omission marker with ordinary job names; when variable framing
such as a very long job name does not fit, the monitor sends a bounded summary
that starts with `+N omitted` instead of the lines. A run keeps only a bounded
prefix of its lines in memory (at most the delivery limit, or 1 MiB when the
limit is disabled, counting a small fixed overhead per line) but counts every
match, so the omitted count is exact and an `ERROR:`/`WARN:` line past the
retained prefix still sets the label.

## Continuous Job Classification Order

A continuous job checks a line for a negated completion word (`not complete`)
first, then for a level prefix (`ERROR:`, `WARN:`, `INFO:`, optionally after a
timestamp), then for the failure/warning/completion words in the continuous-job
table. Tokens such as `fail=0` are not failures; the phrase `0 errors` still
contains `error`.
