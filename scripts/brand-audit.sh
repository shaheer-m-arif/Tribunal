#!/usr/bin/env bash
# Notitia brand audit for the Swift sources. Exits non-zero on any violation.
set -u
cd "$(dirname "$0")/.."
SRC=Tribunal
fail=0
check() { # name, pattern, extra grep args
  local hits
  hits=$(grep -rnE "$2" "$SRC" --include=*.swift ${3:-} | grep -v "Shared/Theme.swift" || true)
  if [ -n "$hits" ]; then echo "FAIL: $1"; echo "$hits"; fail=1; fi
}
check "colour literals outside Theme.swift" 'Color\((red|white|black|hue|\.sRGB)|Color\.(red|green|blue|orange|yellow|black|white|gray|pink|purple)|UIColor\((red|white)|#colorLiteral|\.(red|green|blue|orange|yellow|white|black)\)'
check "gradients" 'LinearGradient|RadialGradient|AngularGradient|MeshGradient'
check "shadows" '\.shadow\('
emoji=$(python3 - <<'PY'
import pathlib, re
bad = re.compile("[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B50\u2B55]")
for f in pathlib.Path("Tribunal").rglob("*.swift"):
    for n, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
        if bad.search(line): print(f"{f}:{n}: {line.strip()}")
PY
)
if [ -n "$emoji" ]; then echo "FAIL: emoji in sources"; echo "$emoji"; fail=1; fi
check "bundled third-party analytics" 'Firebase|Crashlytics|Sentry|Mixpanel|Amplitude'
check "brokerage integration" 'Questrade|Wealthsimple|Alpaca|Interactive ?Brokers|placeOrder'
# The seal may appear only in the wordmark, document (verdict) header and the confirmation stamp.
seal=$(grep -rn "SealView(\|SealStamp(" "$SRC" --include=*.swift | grep -v "Shared/Theme.swift" | wc -l | tr -d ' ')
if [ "$seal" -gt 2 ]; then echo "FAIL: seal used in $seal places outside Theme.swift (max 2: verdict stamp and any header)"; fail=1; fi
# Disclaimer: exactly one occurrence of the footer line.
disc=$(grep -rn "not financial advice" "$SRC" --include=*.swift | wc -l | tr -d ' ')
if [ "$disc" -ne 1 ]; then echo "FAIL: expected exactly 1 disclaimer line, found $disc"; fail=1; fi
# Secrets.
secrets=$(grep -rnE 'sk-ant-|apikey=[A-Za-z0-9]{16,}|live-[A-Za-z0-9-]{16,}' . --include=*.swift --include=*.json --include=*.md --include=*.sh --include=*.yml 2>/dev/null | grep -v node_modules | grep -v 'scripts/brand-audit.sh' || true)
if [ -n "$secrets" ]; then echo "FAIL: possible secret in source"; echo "$secrets" | sed -E 's/(sk-ant-|apikey=|live-).{4,}/\1[redacted]/'; fail=1; fi
[ $fail -eq 0 ] && echo "brand audit: OK"
exit $fail
