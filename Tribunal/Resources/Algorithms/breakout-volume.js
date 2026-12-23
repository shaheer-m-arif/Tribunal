const plugin = {
  id: "breakout-volume",
  name: "Breakout with volume",
  version: "1.0",
  description: "Looks for a 50-day high on 1.5x average volume."
};

function evaluate(input) {
  const prior = input.bars.slice(0, -1);
  if (prior.length < 50) return { outcome: "flag", note: "Under 50 days of history." };
  const high = ta.highest(prior.map(b => b.h), 50);
  const rvol = input.facts["px.rel_volume"] || 0;
  const broke = input.price > high;
  return {
    outcome: broke && rvol < 1.5 ? "flag" : "pass",
    signal: broke ? (rvol >= 1.5 ? "breakout" : "thin breakout") : "no breakout",
    note: broke ? "Above the prior 50-day high." : "Still under the prior 50-day high.",
    metrics: { high50: high, to_high_pct: ta.pct(input.price, high), rel_volume: rvol }
  };
}
