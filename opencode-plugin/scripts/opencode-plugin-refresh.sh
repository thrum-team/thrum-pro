#!/usr/bin/env bash
# opencode-plugin-refresh.sh: force OpenCode to refetch the npm plugin
# opencode-thrum-pro and verify the refetch BY EFFECT.
#
# `opencode plugin opencode-thrum-pro --global -f` prints "Installed" and exits 0
# but reuses an existing packages/opencode-thrum-pro@latest cache dir, so a stale
# copy stays stale. The cache key is the spec string, so this checks that npm
# serves the latest tarball, moves exactly that one dir aside, reinstalls, compares
# the cached version with npm's latest, and restores the old dir on any failure.
# OpenCode 2.x (`opencode --version` major >= 2) does the same with `plugin add`
# and its own cache folder, opencode/npm/<spec>/<timestamp>/.
# (A pinned install, opencode-thrum-pro@X, would write the pin into the config and
# freeze future rolls, so it is deliberately not used.)
#
# Usage: scripts/opencode-plugin-refresh.sh [--tag <tag>] [--version <ver>]
# Opts:  --tag <tag>              dist-tag to install (overrides OPENCODE_DIST_TAG)
#        --version <ver>          expected npm version (overrides OPENCODE_EXPECT_VERSION)
# Env:   XDG_CACHE_HOME           (default $HOME/.cache)
#        OPENCODE_CMD             (default opencode)
#        NPM_CMD                  (default npm)
#        THRUM_CMD                (default thrum; *-rc.*|*-dev.* selects the rc dist-tag)
#        OPENCODE_DIST_TAG        (optional override: latest or rc)
#        OPENCODE_EXPECT_VERSION  (optional expected npm version; *-rc.*|*-dev.* selects rc)
#        OPENCODE_REFRESH_TIMEOUT (seconds, default 600; used only if timeout(1) exists)
# Exit:  0 refreshed and verified; 1 on an unfetchable tarball or version expectation
#        mismatch (cache untouched), install failure, npm failure, a missing cached
#        package.json, or a version mismatch (previous copy restored); 2 on bad args.
#        Restart each OpenCode agent to load it.
# Bash 3.2 / BSD portable.
set -u

oc="${OPENCODE_CMD:-opencode}"
npm_cmd="${NPM_CMD:-npm}"
thrum_cmd="${THRUM_CMD:-thrum}"
secs="${OPENCODE_REFRESH_TIMEOUT:-600}"

tag="${OPENCODE_DIST_TAG:-}"
expect_version="${OPENCODE_EXPECT_VERSION:-}"

usage() {
  echo "Usage: scripts/opencode-plugin-refresh.sh [--tag <tag>] [--version <ver>]" >&2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --tag)
      [ "$#" -ge 2 ] && [ -n "$2" ] || { usage; exit 2; }
      tag="$2"
      shift 2
      ;;
    --tag=*)
      tag="${1#--tag=}"
      [ -n "$tag" ] || { usage; exit 2; }
      shift
      ;;
    --version)
      [ "$#" -ge 2 ] && [ -n "$2" ] || { usage; exit 2; }
      expect_version="$2"
      shift 2
      ;;
    --version=*)
      expect_version="${1#--version=}"
      [ -n "$expect_version" ] || { usage; exit 2; }
      shift
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [ -z "$tag" ]; then
  case "$expect_version" in
    *-rc.*|*-dev.*) tag="rc" ;;
    *)
      tv="$("$thrum_cmd" --version 2>/dev/null || true)"
      case "$tv" in
        *-rc.*|*-dev.*) tag="rc" ;;
        *)              tag="latest" ;;
      esac
      ;;
  esac
fi
if [ "$tag" = "latest" ]; then
  spec="opencode-thrum-pro"
else
  spec="opencode-thrum-pro@$tag"
fi

# The installed major version picks the command and cache; unreadable is 1.x.
major="$("$oc" --version 2>/dev/null </dev/null | sed -n '1s/^[^0-9]*\([0-9][0-9]*\)\..*/\1/p')"
major="${major:-1}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/opencode"
if [ "$major" -ge 2 ]; then
  d="$cache/npm/opencode-thrum-pro@$tag"
  sub="*/"
  manual="$0 --tag $tag"
  restart="to load it, restart each OpenCode agent; if you start OpenCode yourself, run 'opencode service restart'"
  set -- plugin add "$spec"
else
  d="$cache/packages/opencode-thrum-pro@$tag"
  sub=""
  manual="opencode plugin $spec --global -f"
  restart="restart OpenCode to load it"
  set -- plugin "$spec" --global -f
fi

# Resolve npm dist-tag and prove its tarball is served BEFORE touching the cache:
# right after a publish, `npm view` reports the new version minutes before the
# tarball stops 404ing, and an internal npm registry may not mirror the package.
reg="$("$npm_cmd" config get registry 2>/dev/null | tr -d '[:space:]')"
[ -n "$reg" ] || reg="(unknown)"

want="$("$npm_cmd" view "$spec" version 2>/dev/null)"
nrc=$?
want="$(printf '%s' "$want" | tr -d '[:space:]')"
if [ "$nrc" -ne 0 ] || [ -z "$want" ]; then
  echo "opencode-plugin-refresh: $spec not found in npm registry $reg (rc=$nrc); cache left as is." >&2
  echo "opencode-plugin-refresh: if you use an internal npm registry, mirror opencode-thrum-pro or install from the public registry:" >&2
  echo "  npm_config_registry=https://registry.npmjs.org $manual" >&2
  exit 1
fi
if [ -n "$expect_version" ] && [ "$want" != "$expect_version" ]; then
  echo "opencode-plugin-refresh: $spec (tag $tag) resolves to '$want', expected '$expect_version' (set --tag / OPENCODE_DIST_TAG matching the bundle being rolled)" >&2
  exit 1
fi
if ! "$npm_cmd" pack "opencode-thrum-pro@$want" --dry-run >/dev/null 2>&1; then
  echo "opencode-plugin-refresh: tarball for opencode-thrum-pro@$want (tag $tag) not fetchable from npm registry $reg; cache left as is." >&2
  echo "opencode-plugin-refresh: retry in a few minutes after a fresh publish, or if you use an internal npm registry, mirror opencode-thrum-pro or install from the public registry:" >&2
  echo "  npm_config_registry=https://registry.npmjs.org $manual" >&2
  exit 1
fi

tmo_cmd=""
if command -v timeout >/dev/null 2>&1; then
  tmo_cmd="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  tmo_cmd="gtimeout"
fi

# Move the current dir aside and put it back if the refresh fails, so a failed
# install never leaves the box without the plugin.
old=""
if [ -d "$d" ]; then
  old="$d.refresh-old.$$"
  mv "$d" "$old" || { echo "opencode-plugin-refresh: cannot move $d aside" >&2; exit 1; }
fi
# When the entry was already listed, keep the config files the user had, edited by the
# sed script $1, and remove one that the plugin command created.
put_back() {
  [ -n "${listed:-}" ] || return 0
  for c in "$cfg"/opencode.json{,c}; do
    if [ ! -f "$c.refresh-old.$$" ]; then [ -L "$c" ] || rm -f "$c"
    elif sed -E "$1" "$c.refresh-old.$$" >"$c"; then rm "$c.refresh-old.$$"
    else echo "opencode-plugin-refresh: cannot rewrite $c; previous content is at $c.refresh-old.$$" >&2; return 1; fi
  done
}
fail() {
  echo "opencode-plugin-refresh: $1" >&2
  put_back ""
  if [ -n "$old" ]; then
    if [ -e "$d" ]; then rm -r "${d:?}" || { echo "opencode-plugin-refresh: cannot remove failed $d; previous copy kept at $old" >&2; exit 1; }; fi
    mv "$old" "$d" && echo "opencode-plugin-refresh: restored the previous copy" >&2 \
      || echo "opencode-plugin-refresh: restore failed; previous copy kept at $old" >&2
  fi
  exit 1
}

run_oc() {
  if [ -n "$tmo_cmd" ]; then
    "$tmo_cmd" -k 10 "$secs" "$oc" "$@"
  else
    "$oc" "$@"
  fi
}

# The plugin command (1.x and 2.x) can copy an existing entry into a second config file,
# or miss a stale one. So configs that list the package are restored, then only the spec changes.
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
listed=""
if cat "$cfg"/opencode.json{,c} 2>/dev/null | grep -v '^[[:space:]]*//' | grep -Eq '"opencode-thrum-pro(@[^"/]*)?"'; then
  for c in "$cfg"/opencode.json{,c}; do [ ! -f "$c" ] || cp "$c" "$c.refresh-old.$$" || fail "cannot back up $c"; done
  listed=1
fi
run_oc "$@"
rc=$?
[ "$rc" -eq 0 ] || fail "opencode plugin install failed (rc=$rc)"

# 2.x: the newest timestamp sorts last.
for pj in "$d"/${sub}node_modules/opencode-thrum-pro/package.json; do :; done
[ -f "$pj" ] || fail "missing $pj after install"
have="$(awk -F'"' '$2 == "version" {print $4; exit}' "$pj")"
[ "$have" = "$want" ] || fail "cached version '$have' != npm $tag '$want'"

put_back "/^[[:space:]]*\/\//!s#\"opencode-thrum-pro(@[^\"/]*)?\"#\"$spec\"#g" || fail "cannot update the config"

if [ -n "$old" ]; then
  rm -r "${old:?}" || echo "opencode-plugin-refresh: could not remove previous copy $old" >&2
fi
echo "opencode-plugin-refresh: opencode-thrum-pro $have cached (matches npm $tag); $restart"
exit 0
