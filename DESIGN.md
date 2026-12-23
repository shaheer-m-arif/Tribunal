# DESIGN.md — Tribunal (working name)

Design spec. How to build and use the app is in `README.md`.

A personal iOS app: type a ticker, and a panel of adversarial AI analysts tears it apart, argues, and returns a GO / WAIT / NO-GO verdict, alongside a chart, news, and key data. It works like a pocket Bloomberg terminal with a built-in prosecutor.

Each person builds it for themselves with their own API keys, sideloaded through Xcode. It is not on the App Store.

---

## 0. Non-negotiables (read first, never violate)

1. **Read-only. No brokerage integration, ever.** The app never places, stages, or links orders. It must never hold brokerage credentials or OAuth tokens. It outputs analysis only.
2. **No secrets in the repo.** The Claude, FMP and Zoya API keys go into the iOS Keychain, entered once on a Settings screen. Never put them in source, `Info.plist`, `.xcconfig` committed to git, or `UserDefaults`. Add `Secrets*.xcconfig` to `.gitignore` before the first commit.
3. **Hard spend caps on the Claude API.** Every analysis run has a token and dollar budget (§6). If a run would exceed it, the run aborts and shows a partial result. There is also a daily cap, and an emergency kill switch in Settings.
4. **The LLM never does arithmetic that matters.** Indicators, ratios, reward:risk, position sizing, and scores are computed deterministically in Swift. Agents receive those numbers and interpret them. They do not invent or recompute them.
5. **Every factual claim from an agent must cite a source** (a data field ID from the snapshot or a URL from web search). Uncited claims are dropped by the validator before display.
6. **Verdicts can be blocked by deterministic gates (§5.3)** regardless of what the agents say. The LLM cannot override a hard gate.
7. A one-line footer on the verdict screen reads "Research tool, not financial advice." Keep it to that one line and do not add any more disclaimers.

---

## 1. Stack

- **Swift 6, SwiftUI, iOS 18+** (raise to the current SDK if Xcode requires it). Use the Observation framework (`@Observable`), not Combine.
- **Swift Concurrency** for everything async. Use `TaskGroup` to run agents in parallel. Use `actor` for the API clients and the budget tracker.
- **SwiftData** for local persistence: the watchlist, run history, cached snapshots, and cost ledger.
- **No backend.** The phone calls the Claude API and FMP directly. This is acceptable because it is a single-user personal app with the keys in the Keychain. If this ever ships to anyone else, a proxy backend becomes mandatory first.
- **Charting:** TradingView **Lightweight Charts** (Apache-2.0) bundled locally inside a `WKWebView`, fed with our own OHLCV data through a JS bridge. Do not use the TradingView embed widget: it cannot take our overlay lines. Keep the TradingView attribution link that the license requires.
- **Dependencies:** keep them minimal. Swift Package Manager only. No Alamofire; use `URLSession` directly.

Before writing any Claude API code, **check docs.claude.com for the current Messages API, the web search server tool version string, and structured output / tool-use JSON schema support.** Do not rely on memorized tool version strings.

---

## 2. Data layer

### Primary: Financial Modeling Prep
Build `FMPClient` (an actor) that retries with backoff on 429/5xx and fetches all blocks for a ticker in parallel. Verify each endpoint against the current FMP "stable" API docs. Endpoint paths change, so don't hardcode them from memory. Pull the following:

**No data caching. Every run fetches everything live.** The owner trades off this app, so stale data is a bug, not an optimization. `FMPClient` has no TTL cache. The only exception is de-duplicating identical requests that are in flight at the same moment (two views asking for the same quote in the same second share one network call). History screens show stored past runs, labeled with their timestamp, and their data is never reused for a new run.

| Block | Data |
|---|---|
| Quote | price, change, volume, avg volume, market cap, 52w range |
| Profile | sector, industry, country, exchange, currency, description |
| OHLCV | daily (2y) + intraday (5m, 5d) |
| Fundamentals | income, balance sheet, cash flow (TTM + 5y), key ratios |
| Analyst | consensus rating, price targets (high/low/median/consensus), recent upgrades/downgrades, EPS/revenue estimates |
| Earnings | next earnings date, last 8 quarters surprise history |
| Ownership | insider transactions (90d), institutional changes |
| Short interest | if available on the plan |
| News | ticker news + press releases (last 14d) |

**Freshness rules:**
- Every `TickerSnapshot` field carries its own `fetchedAt` timestamp. The UI shows the data age next to the price ("as of 23:18:04").
- **Live quote refresh:** while the terminal is open during market hours, poll the quote every 5s and the intraday bars every 60s (or use FMP's websocket if the plan includes it). Stop polling when the app is backgrounded.
- **Pre-verdict re-check:** right before the Judge runs, re-fetch the quote. If price moved more than 1 ATR or 2% (whichever is smaller) since the snapshot was taken, re-run the Quant and recompute the levels and gates before the Judge sees anything. The Judge must never rule on prices that are no longer true.
- **Market-state awareness:** detect pre-market / regular / after-hours / closed, and label the quote accordingly. Gates and sizing use the latest tradeable price, and the verdict card flags it when the market is closed.
- If any required block fails to fetch, the run stops and says which one. Never silently fall back to old data.

### Deterministic analytics (Swift, unit-tested)
`Analytics` module, pure functions, no I/O:
- SMA 20/50/200, EMA 9/21, RSI(14), MACD, ATR(14), Bollinger, VWAP (intraday)
- Relative volume, gap %, distance from 52w high/low, max drawdown (1y)
- Support/resistance: swing-pivot detection + volume-cluster levels. Return the top 3 of each with a strength score.
- Realized volatility (20d, 60d), beta vs SPY
- Valuation: P/E, forward P/E, EV/EBITDA, P/FCF, PEG vs. sector median (from FMP sector data if available)
- Quality: ROIC, gross/operating margin trend, net debt/EBITDA, interest coverage, FCF conversion
- Earnings proximity: days to the next report

All of it gets packed into one immutable `TickerSnapshot` struct, and every field gets a stable ID (e.g. `val.pe_fwd`, `tech.rsi14`). The agents cite these IDs.

---

## 3. The Tribunal: agents

Six model calls per run: five analysts in parallel, then one judge. Each analyst also gets the Claude API **web search tool** with a per-agent cap on uses (§6).

| # | Agent | Personality | Mandate | Model |
|---|---|---|---|---|
| 1 | **The Bull** | Persuasive growth PM, optimistic but evidence-bound | Build the strongest honest long case. Must name what would prove it wrong. | `claude-sonnet-5-5` |
| 2 | **The Bear** | Short-seller, forensic, contemptuous of hype | Build the strongest short case: accounting red flags, dilution, insider selling, competitive threats, crowded trade. | `claude-sonnet-5-5` |
| 3 | **The Quant** | Cold, terse, speaks only in numbers | Technicals, momentum, volume, volatility regime, levels. Proposes entry zone / invalidation / target **as levels from the snapshot only**. | `claude-haiku-5-5` |
| 4 | **The Auditor** | Old-school value investor, Graham disciple, unimpressed | Valuation vs. history and peers, balance sheet, cash quality, analyst target dispersion and revision trend. | `claude-sonnet-5-5` |
| 5 | **The Macro Hawk** | Paranoid risk officer | Sector/macro/geopolitical exposure, rates, commodity linkage, upcoming event risk (earnings, FOMC, CPI), news sentiment shift. | `claude-haiku-5-5` |
| J | **The Judge** | Impartial, blunt, allergic to weak reasoning | Weighs all five, scores the argument quality, and writes the verdict. Explicitly calls out which agent argued badly. | `claude-opus-5-5` |

### Rules for every analyst
- Input: `TickerSnapshot` (JSON), plus the user's mode (§5.1) and position context.
- Must use web search to check for **news, analyst actions, and catalysts from the last 14 days** that are not already in the snapshot.
- Must take a side: `LONG`, `SHORT`, or `AVOID`. "Neutral" is not allowed. `AVOID` must be argued for like a position, not used as a cop-out.
- Conviction is an integer from 1 to 10. The analyst must state the single strongest point *against* its own side.
- Output: **strict JSON only**, validated against the schema below. If the output is invalid, retry once with the validation error appended. On a second failure, mark the agent `failed` and continue.

```json
{
  "agent": "bear",
  "stance": "SHORT | LONG | AVOID",
  "conviction": 7,
  "headline": "One sentence, under 20 words",
  "thesis": ["3-5 bullets, each with a citation"],
  "kill_shot": "Strongest point against own stance",
  "catalysts": [{"event": "Q4 earnings", "date": "2027-01-28", "direction": "risk"}],
  "levels": {"entry": null, "invalidation": null, "target": null},
  "citations": [{"id": "val.pe_fwd"}, {"url": "https://...", "title": "...", "date": "..."}]
}
```

- `levels` is only allowed from the Quant, and the Judge validates each level against the snapshot's computed S/R levels and ATR.

### Optional round 2: Cross-examination (toggle, default ON)
Each analyst receives the other four headlines and theses and gets exactly one rebuttal (≤3 bullets, JSON). This is a cheap call: the snapshot is not resent; a cached prompt prefix is reused (§6). It adds bite and catches lazy theses.

### The Judge
- Input: the snapshot summary, all analyst outputs, the rebuttals, and the **gate results from §5.3**.
- Output JSON: `verdict` (GO / GO_HALF / WAIT / NO_GO), `tribunal_score` 0–100, `deciding_reason` (one line), `best_argued` + `worst_argued` agent with a one-line reason each, the final `levels` (entry/stop/target, taken from the Quant and validated), `what_changes_my_mind` (2–3 concrete triggers), and `dissent` (the strongest minority view).
- **The Judge cannot output GO if any hard gate failed.** Enforce this in Swift after parsing, not just in the prompt.

### Prompt files
Keep the persona prompts in `Resources/Prompts/*.md` so they can be tuned without code changes. Every prompt ends with the JSON schema and an instruction to output nothing but JSON.

---

## 4. Scoring (deterministic, computed in Swift)

`tribunal_score` = the Judge's score, clamped by deterministic adjustments:
- The conviction-weighted stance balance across the analysts (LONG = +1, AVOID = 0, SHORT = −1) maps to a base of 0–100.
- **Agreement penalty:** if all five agree, subtract 10 and flag "consensus = crowded?" Unanimity is a warning, not a feature.
- **Citation penalty:** −3 per dropped uncited claim.
- The Judge's number and the computed number are both displayed. If they diverge by more than 20 points, show a flag.

Score bands: **75+ GO, 50–74 WAIT (near-edge), <50 NO-GO.**

---

## 5. Brutality layer

### 5.1 Modes (selected per run)
- **Swing (default):** spot equity, days to weeks.
- **Pre-earnings run-up:** enter 10–14 days pre-report, exit before the report, never hold through it.
- **Momentum continuation:** gap ≥5% on ≥2× relative volume.
- **Oversold bounce:** a quality name down 8–15% with RSI < 30.
- **Long-term hold:** valuation and quality weighted, technicals de-weighted.

The mode changes the agent emphasis and which gates apply.

### 5.2 Account context (Settings, optional)
These are inputs only. They are never pulled from a broker. Account value, cash, existing positions (ticker + weight), today's P&L, this week's P&L, and consecutive losers.

### 5.3 Hard gates (deterministic, can force NO-GO)
These are the trade-gate defaults. Each one is overridable in Settings, with the override logged on every run that uses it.
1. **Circuit breaker:** daily loss ≥3% → NO-GO. Weekly loss ≥6% → NO-GO. 3+ consecutive losers → max verdict GO_HALF.
2. **Reward:risk < 2:1** using the validated levels → NO-GO.
3. **Position sizing:** the risk per trade is 2% of the account. The position is capped at 15% of the account and at (cash − a 25% buffer). Show the math table: account, $risk, entry, stop, distance %, shares, position value, % of account.
4. **Earnings inside the holding window** (any mode except pre-earnings, and pre-earnings must exit before the report) → flag. If the stop is wider than the expected move, → NO-GO.
5. **Concentration:** the new position adds to an existing exposure cluster (AI semis, gold, energy) above 30% → flag.
6. **Liquidity:** avg $ volume < $5M/day or a wide spread → NO-GO.
7. **Fresh-buy test:** if the user marks "already holding, averaging down," the Bear and the Judge must explicitly answer "would you buy this today with zero position?" A "no" forces NO-GO.
8. **Employer policy flag:** if the name matches the user's local restricted list (`Resources/employer_policy.json`, gitignored), show its message as a banner.
9. **Halal screen (flag, not a gate unless toggled):** from the Zoya API (AAOIFI). When toggled into a gate, only an explicit "compliant" passes; no key, no report or a failed call blocks. A sandbox key counts as not screened. Show "Data provided by Zoya" with its link next to the data.
10. **User algorithms:** JavaScript files run on device (`docs/ALGORITHMS.md`). Their results are citable facts. They can only tighten a verdict.

---

## 6. Cost control (Claude API)

- **Budget per run:** default **$0.75**, hard abort at $1.50. **Daily cap:** $10. All of it is configurable. The `BudgetTracker` actor reads the `usage` from each response, prices it from a local rate table (`Resources/pricing.json`, which the user updates manually), and writes it to the SwiftData cost ledger.
- **Prompt caching (within a single run only):** put the snapshot plus the shared system preamble first and mark it cacheable, so all five agents and round 2 reuse it *during that run*. This caches the prompt text Claude reads, not market data, and it never carries anything across runs. Every new run builds a fresh snapshot. Freshness is unaffected, and this cuts the input cost of each run by roughly half or more.
- **Web search caps:** max 3 searches per analyst, and 0 for the Judge. Analysts must restrict searches to the last 14 days and prefer results from the last 48 hours.
- **max_tokens:** analysts 4,000, rebuttals 1,200, Judge 3,000 (raised from 1,200/400/1,500 after live runs: web search output counts toward the limit and truncated every analyst). Real cost is bounded by the per-run budget, not by these ceilings.
- **No snapshot reuse.** Re-running a ticker always pulls fresh data and runs the full panel. The cost levers are Quick mode and the budgets, never stale inputs.
- **Quick mode:** Quant + Bear + Judge only, no round 2. Use it for fast screening.
- The Settings screen shows today's spend, this month's spend, and the average cost per run.

Show a live cost meter on the run screen.

---

## 7. UI

Dark, dense, terminal-inspired, but native SwiftUI. Use monospaced digits (`.monospacedDigit()`) everywhere numbers appear. Use one accent color for GO, one for NO-GO, and one amber for WAIT. No gradients and no emoji.

**Screens:**
1. **Command bar (home):** a ticker input with autocomplete (FMP search), the watchlist with live price and the last verdict badge, and recent runs.
2. **Ticker terminal**, as tabs or a vertically stacked scroll:
   - **Header:** price, change, volume vs avg, market cap, the next earnings countdown.
   - **Chart:** Lightweight Charts candles + volume. Toggleable overlays: SMA 50/200, EMA 9/21, VWAP, auto S/R lines, the Judge's entry/stop/target as labeled horizontal lines, and earnings markers on the time axis. Timeframes: 5m / 1D / 1W.
   - **Key stats grid:** valuation, quality, technical, and analyst consensus + target range bar (low–median–high vs current).
   - **News:** the 14-day feed with the source and time. Tapping opens `SFSafariViewController`.
3. **Tribunal run screen:** five agent cards stream in as they finish, each showing the persona name, stance chip, conviction bar, headline, and an expandable thesis with tappable citations. Then the round 2 rebuttals. Then the **Verdict card:** a big GO / WAIT / NO-GO, the score, the deciding reason, gate results (failures only), the sizing table, what changes the verdict, the dissent, and the best/worst argued agent. A one-line footer: "Research tool, not financial advice."
4. **History:** past runs per ticker, with the verdict and the price at run time vs now. This is the honest scorecard for whether the Tribunal is any good.
5. **Settings:** API keys (Keychain), budgets, the kill switch, account context, gate overrides, the mode default, Shariah gate toggle, and models per agent.

Haptics: one on verdict arrival. Pull-to-refresh on the terminal.

---

## 8. Project structure

```
Tribunal/
  App/                TribunalApp.swift, RootView
  Core/
    Networking/       FMPClient, ClaudeClient, RetryPolicy
    Security/         KeychainStore
    Budget/           BudgetTracker, PricingTable
    Persistence/      SwiftData models (Run, Snapshot, CostEntry, WatchItem)
  Analytics/          Indicators, Levels, Valuation, Halal, Gates, Sizing, Algorithms (tested)
  Tribunal/
    Agents/           AgentSpec, AgentRunner, Orchestrator, SchemaValidator
    Judge/            Judge, VerdictEnforcer
  Features/
    CommandBar/  Terminal/  Chart/  Run/  History/  Settings/
  Resources/
    Prompts/*.md  pricing.json  chart/ (lightweight-charts.js, chart.html)
TribunalTests/        Analytics + Gates + Validator + Enforcer tests with fixture snapshots
```

---

## 9. Engineering rules

- Use complete files when creating or rewriting. No `// ... rest unchanged`.
- No force unwraps outside of tests. Typed errors per module. Show user-facing errors as an inline banner, not an alert spam.
- Every analytics function and gate has unit tests with fixture data. Use a recorded FMP response set under `TribunalTests/Fixtures` so the tests run offline.
- Mock `ClaudeClient` with recorded JSON outputs so the UI and orchestrator can be built without spending tokens. **Default to mock mode in DEBUG** until the user flips it.
- Log every run: inputs hash, model IDs, tokens, cost, latency, and validator drops. This goes to SwiftData only, not to any third party.
- No analytics SDKs, crash reporters, or telemetry.
- Background behavior: a run continues while the app is foregrounded. If the app is backgrounded mid-run, persist the partial results and resume or abort cleanly. Do not pretend a background task will finish.

---

## 10. Build order (each milestone ends runnable on device)

1. **Skeleton:** the Xcode project, Keychain settings screen, `FMPClient` + the quote/profile/OHLCV endpoints, the command bar, and the terminal header.
2. **Chart:** the Lightweight Charts bridge with candles, volume, and MAs, plus the timeframe switch.
3. **Analytics + snapshot:** all indicators, S/R levels, and valuation/quality metrics, with tests. Then the key stats grid and the news tab.
4. **Gates + sizing + Shariah:** deterministic, tested, and shown on the terminal even before the AI is wired in.
5. **Tribunal in mock mode:** the orchestrator, schema validator, streaming agent cards, Judge, VerdictEnforcer, and verdict card.
6. **Live Claude API:** the real client, web search tool, prompt caching, BudgetTracker, cost meter, and kill switch.
7. **Overlays:** the Judge levels and earnings markers on the chart. Round 2 cross-examination.
8. **History + scorecard,** then polish.

Stop at the end of each milestone, summarize what changed, and list what to test on the device.

---

## 11. Device install notes

- With a **free Apple ID**, sideloaded builds expire after 7 days and must be reinstalled from Xcode. A paid Apple Developer account extends this to a year. This is the user's call; do not engineer around it.
- Enable Developer Mode on the iPhone. Use automatic signing with the user's team.
- Bundle ID: `$(BUNDLE_ID_PREFIX).tribunal`, set in `Config/Local.xcconfig`.

---

## 12. What this app must not become

- An auto-trader, or anything that connects to Questrade, Wealthsimple, or any broker API.
- A firehose of disclaimers. One line is enough.
- A yes-machine. If the evaluation history (§7.4) shows that GO verdicts underperform, the prompts and gates get stricter. The Bear's weight goes up before the Bull's does.
