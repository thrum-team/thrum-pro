# Rewriting and auditing memories

## Stays vs. goes

**Stays:** the current rule and its full scope words; its current exceptions;
the current ruling's owner, date and quote; the reason (a past incident only
when the Why is empty without it, kept to two lines); every still-current
precondition, command, control and bound.

**Goes:** replaced statements, their quotes and dates; "first X, then Y"
narratives; exceptions that no longer apply; evidence that only supported a
replaced statement; markers such as "UPDATE", "CORRECTED", "SUPERSEDED",
"REVERSED", "STRICKEN", "later", "(late)" and strikethrough.

## Rewriting a memory

1. Read the memory, every memory it links to, and every memory on the same topic
   (search by topic, not only title). If it names a live source (a config key,
   skill, template, bead), read that too. When the live source is newer, the
   memory says "read X at the moment of use" instead of restating X.
2. List every distinct statement it makes, with its date or position.
3. Decide the current rule point by point. For each point, the latest owner
   statement on that point governs. A later statement replaces an earlier one
   only when it covers the same scope; a narrower later statement is an
   exception, and the earlier statement still governs everywhere else. If two
   statements have the same scope and no clear order, mark the memory AMBIGUOUS,
   change nothing, and put the exact question to the owner.
4. Rewrite in the shape from `SKILL.md`, one section per independent rule.
5. Rewrite every summary to match.
6. If another memory states the same rule, move every still-current point into
   the memory you keep, then reduce the other to a one-line body ("Merged into
   <name>.") and re-point or remove its index entries. Never reduce a memory to
   a pointer before its current points have moved.
7. Self-check (all must be yes): a reader can act correctly after the first
   section alone; each rule is stated once, with no earlier version beside it;
   every summary matches the body; no other memory states a different version;
   no scope word, current exception, precondition or reason was lost.
8. Report each memory as REWRITTEN, MERGED INTO x, AMBIGUOUS (question) or
   UNCHANGED (why), and say in one line which rules were kept, dropped (and why)
   or moved (and where).

## Index entries

An index entry is one `[text](file.md)` link. Rewrite only that link's text;
leave the other entries on its line alone. Follow any format contract the index
states about itself (caps, demotion). An index entry that marks a memory as
superseded or corrected is itself a timeline: rewrite it to the current rule or
remove it.

## Auditing a store

Grep the store for the markers above and for topics that more than one memory
covers, then follow the steps for each hit. A grep finds only marked memories,
so also read the memories that share a topic with a hit.

Never invent a rule. When unsure whether a statement is still current, ask.
