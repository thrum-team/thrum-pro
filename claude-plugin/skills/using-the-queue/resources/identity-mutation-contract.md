# Identity-field mutation: queue vs. state (two intentional shapes)

`queue update` / `queue item update` and `state set` handle identity-field
mutation differently. This is an intentional two-shape convention chosen per
domain, not an inconsistency - do not "fix" one to match the other.

**`queue.update` / `queue.item.update`**: wrapped by `RejectIdentityKeysHandler`, which returns a typed
`*queue.ErrImmutableField` error (`queue: cannot modify immutable field %q`) if a raw identity key (`id`, `agent_id`,
`created_at` for bundles; `id`, `created_at` for items) appears in the wire payload at all - checked BEFORE decode,
fail-closed. Note: `QueueUpdateRequest`/ `QueueItemUpdateRequest` have no JSON fields for these identity keys anyway, so
this wrapper is defense-in-depth, not load-bearing on its own.

**`state.set`**: no reject path at all, and that is by design, per field:

- **Kind/Scope** are the addressing key - a different `(Kind,Scope)` pair
  addresses a DIFFERENT record, so setting them isn't a mutation attempt and
  there's nothing to reject.
- **Class** is derived server-side from the kind registry; no wire field
  exists for a caller to even attempt to set it.
- **CreatedAt** is server-stamped once at creation (on the fleet tier it's
  actually derived from `UpdatedAt` at read time rather than stored
  independently); not client-spoofable, and `StateSetRequest` has no field to
  smuggle it through.
- **EstablishedBy** is influenceable only via `CallerAgentID` on a
  non-peercred transport (browser/WS, unit tests) - but that is a general,
  already-documented property of the RPC layer (identity trust depends on
  transport), not something unique to `state.set`, and it is explicitly out
  of scope per the project's security model: "Thrum does not attempt
  to prevent agent identity forgery" is an owner ruling, stated as
  [INTENDED] and permanent, not tracked as debt.

**The convention, stated plainly:** queue rejects raw identity keys at the
wire as defense-in-depth (even though its request types don't have those
fields anyway); state has no reject path because its identity/system-derived
fields are either addressing semantics (not a mutation) or server-derived/
unspoofable (nothing to reject). Two different but each internally-consistent
shapes, chosen by domain, not an oversight.

Non-goal: fail-closed reject-symmetry for `state.set` (mirroring queue's
`RejectIdentityKeysHandler`) is a possible future non-security hardening
preference, not built here - out of scope per the project's security model.
