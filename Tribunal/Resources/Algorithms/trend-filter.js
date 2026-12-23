const plugin = {
  id: "trend-filter",
  name: "Trend filter",
  version: "1.0",
  description: "Fails when price is under a falling 200-day average."
};

function evaluate(input) {
  const closes = ta.closes(input.bars);
  const now = ta.sma(closes, 200);
  const before = ta.sma(closes.slice(0, -20), 200);
  if (now === null || before === null) return { outcome: "flag", note: "Under 220 days of history." };
  const down = input.price < now && now < before;
  return {
    outcome: down ? "fail" : "pass",
    signal: down ? "downtrend" : "not a downtrend",
    note: down ? "Price is under a falling SMA 200." : "No falling SMA 200 overhead.",
    metrics: { vs_sma200_pct: ta.pct(input.price, now), sma200_slope_pct: ta.pct(now, before) }
  };
}
