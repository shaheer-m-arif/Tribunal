#!/bin/bash
# Records real FMP responses (AAPL) into TribunalTests/Fixtures.
# The key is read silently, passed to curl via stdin config (not argv), and never written to disk.
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=TribunalTests/Fixtures
BASE="https://financialmodelingprep.com/stable"

read -rs -p "FMP key (hidden): " FMP_KEY; echo
[ -n "$FMP_KEY" ] || { echo "No key entered"; exit 1; }

TO=$(date +%Y-%m-%d)
FROM_EOD=$(date -v-14d +%Y-%m-%d)
FROM_INTRA=$(date -v-4d +%Y-%m-%d)

fetch() { # name, path, query. Only replaces the fixture if FMP answers 200 with a non-error body.
  local name=$1 path=$2 query=$3 tmp code
  tmp=$(mktemp)
  code=$(printf 'url = "%s/%s?%s&apikey=%s"\n' "$BASE" "$path" "$query" "$FMP_KEY" \
    | curl -s -m 30 -K - -o "$tmp" -w "%{http_code}")
  if [ "$code" = "200" ] && python3 -m json.tool < "$tmp" > /dev/null 2>&1 \
     && ! grep -q '"Error Message"' "$tmp"; then
    mv "$tmp" "$DIR/$name.json"
    echo "$name: recorded ($(wc -c < "$DIR/$name.json" | tr -d ' ') bytes)"
  else
    rm -f "$tmp"
    echo "$name: FAILED (HTTP $code), existing fixture left untouched"
    FAILED=1
  fi
}
FAILED=0

fetch quote    quote                      "symbol=AAPL"
fetch profile  profile                    "symbol=AAPL"
fetch search   search-symbol              "query=apple&limit=12"
fetch earnings earnings                   "symbol=AAPL&limit=12"
fetch eod      historical-price-eod/full  "symbol=AAPL&from=$FROM_EOD&to=$TO"
fetch intraday historical-chart/5min      "symbol=AAPL&from=$FROM_INTRA&to=$TO"

unset FMP_KEY
[ "$FAILED" = 0 ] && echo "Done. Tell Claude to update the test assertions." || { echo "Some endpoints failed; nothing was overwritten for those."; exit 1; }
