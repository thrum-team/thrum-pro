# Updating the OpenCode plugin

To force OpenCode to refetch the newest `opencode-thrum-pro` and verify it, run
from the bundle root:

    bash opencode-plugin/scripts/opencode-plugin-refresh.sh

Then, to load it, restart each OpenCode agent; if you start OpenCode yourself, run
`opencode service restart` (2.x). The manual fallback
depends on the major version that `opencode --version` prints.

OpenCode 1.x:

    rm -r "${XDG_CACHE_HOME:-$HOME/.cache}/opencode/packages/opencode-thrum-pro@latest"
    opencode plugin opencode-thrum-pro --global -f

OpenCode 2.x:

    rm -r "${XDG_CACHE_HOME:-$HOME/.cache}/opencode/npm/opencode-thrum-pro@latest"
    opencode plugin add opencode-thrum-pro
