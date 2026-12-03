#!/bin/bash
# Tripwire: fails if Sources/ contains anything that could reach the network,
# update the app, run a debug/demo hook, or launch a subprocess outside Shell.swift.
# Also fails if scripts/bundle.sh declares a Sparkle update key in Info.plist.
set -u
cd "$(dirname "$0")/.."

fail=0

# Fixed strings that must not appear anywhere in Sources/.
banned=(
    'URLSession' 'URLRequest' 'import Network' 'CFNetwork' 'NWConnection'
    'NSURLConnection' 'WKWebView' 'dlopen' 'NSWorkspace.shared.open'
    'CLAUDE_LIGHTS_' 'osascript'
    'api.github.com' 'github.com' 'releases/latest' 'UpdaterEngine'
    'Sparkle' 'SUFeedURL' 'ditto' 'xattr' 'com.apple.quarantine'
    'http://' 'https://'
)
for pat in "${banned[@]}"; do
    hits=$(grep -rnF --include='*.swift' -- "$pat" Sources || true)
    if [ -n "$hits" ]; then
        echo "check-no-network: forbidden '$pat' in Sources:" >&2
        echo "$hits" | sed 's/^/    /' >&2
        fail=1
    fi
done

# Subprocesses: only Shell.swift may create a Process.
hits=$(grep -rnF --include='*.swift' -- 'Process(' Sources | grep -v '^Sources/ClaudeLights/Shell.swift:' || true)
if [ -n "$hits" ]; then
    echo "check-no-network: 'Process(' outside Sources/ClaudeLights/Shell.swift:" >&2
    echo "$hits" | sed 's/^/    /' >&2
    fail=1
fi

# Update keys in the bundle's Info.plist (declared in scripts/bundle.sh).
hits=$(grep -nE 'SUFeedURL|SUEnableAutomaticChecks' scripts/bundle.sh || true)
if [ -n "$hits" ]; then
    echo "check-no-network: update keys in scripts/bundle.sh:" >&2
    echo "$hits" | sed 's/^/    /' >&2
    fail=1
fi

if [ "$fail" -ne 0 ]; then
    echo "check-no-network: FAILED" >&2
    exit 1
fi
echo "check-no-network: OK"
