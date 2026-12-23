// Start here. Edit the id, name and rules, then tap Save.
const plugin = {
  id: "my-first-algo",
  name: "My first algo",
  version: "1.0",
  description: "Flags an overbought RSI."
};

// input: symbol, mode, price, atr, facts, supports, resistances, bars [{t,o,h,l,c,v}] oldest first.
function evaluate(input) {
  const rsi = input.facts["tech.rsi14"];
  if (rsi === undefined) return { outcome: "flag", note: "RSI unavailable." };
  return {
    outcome: rsi > 70 ? "flag" : "pass",     // "pass", "flag" or "fail"
    signal: rsi > 70 ? "stretched" : "normal",
    note: "RSI is " + rsi.toFixed(1),
    metrics: { rsi: rsi }                     // numbers the analysts can cite
  };
}
