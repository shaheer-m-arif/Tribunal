# Add your own algorithm

An algorithm is one `.js` file that looks at a ticker and says `pass`, `flag` or `fail`.

## Add one

In the app: **Settings > Your algorithms**, then one of:

- **Write or paste a new algorithm**: starts from a working template. Tap **Test on live data**, then **Save**.
- **Import a .js file**: from Files, iCloud Drive or a download.
- **Add an example**: trend filter, breakout with volume.

You can also copy files into **Files > On My iPhone > Tribunal > Algorithms**.

## The file

```js
const plugin = {
  id: "gap-check",            // a-z, 0-9, _ or -, unique
  name: "Gap check",
  version: "1.0",
  description: "Flags big gaps."
};

function evaluate(input) {
  const gap = input.facts["px.gap_pct"] || 0;
  return {
    outcome: Math.abs(gap) > 5 ? "flag" : "pass",   // required
    signal: gap > 0 ? "gap up" : "gap down",        // optional, up to 40 characters
    note: "Gap of " + gap.toFixed(1) + "%",         // optional, up to 300 characters
    metrics: { gap: gap }                           // optional, up to 20 numbers
  };
}
```

## Input

| Field | Meaning |
|---|---|
| `symbol`, `mode` | ticker; `swing`, `preEarnings`, `momentum`, `oversoldBounce` or `longTerm` |
| `price`, `atr` | latest tradeable price; ATR 14 (may be null) |
| `facts` | the snapshot by ID, for example `facts["tech.rsi14"]`, `facts["val.pe_fwd"]`. A missing value is `undefined` |
| `supports`, `resistances` | price levels |
| `bars` | about two years of daily bars, oldest first: `{t, o, h, l, c, v}` (`t` is seconds since 1970) |

Helpers: `ta.closes(bars)`, `ta.sma(values, n)`, `ta.ema(values, n)`, `ta.highest(values, n)`, `ta.lowest(values, n)`,
`ta.pct(a, b)`.

In **All scenarios** runs, `mode` is the app's currently selected mode, not each scenario in turn.

## What happens with the result

- It appears under **Your algorithms** in the gates and stats.
- Each metric becomes a fact such as `algo.gap-check.gap` that the analysts and judge can cite.
- By default a `fail` is only a warning. Turn on **A "fail" forces NO-GO** to make it block. A blocking algorithm that
  crashes or times out also blocks, because its check did not happen.
- An algorithm can only make a verdict stricter. It can never turn a NO-GO into a GO.

## Limits and safety

- No network, file or app access. No `import` or `require`.
- 2 seconds per run, 200 KB per file. After a timeout, restart the app before that script will run again.
- Your note and signal text is sent to Claude as part of the snapshot. Read third-party scripts before adding them.
