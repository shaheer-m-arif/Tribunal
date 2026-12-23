<p align="center">
  <img src="docs/media/banner.svg" alt="Tribunal. Five AI analysts argue about your stock. One judge rules." width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-18%2B-black" alt="iOS 18+">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license">
  <img src="https://img.shields.io/badge/demo-no%20API%20keys-2ea043" alt="Demo needs no API keys">
  <img src="https://img.shields.io/badge/broker%20access-none-critical" alt="No broker access">
</p>

<p align="center">
  <b>Type a ticker. Watch five AI analysts fight about it. Get a verdict: GO, WAIT or NO-GO.</b><br>
  A pocket research terminal for iPhone with a built-in prosecutor.
</p>

<p align="center">
  <img src="docs/media/tribunal.gif" alt="Analyst cards arriving one by one, then a WAIT verdict" width="300">
</p>

## Try it in one command

No API keys, no sign-up, no money. You need a Mac with Xcode and `brew install xcodegen`.

```bash
git clone https://github.com/shaheer-m-arif/Tribunal && cd Tribunal && ./scripts/demo.sh
```

The demo puts **Moonshot Toaster Co. (TOAST)** on trial. The company is made up and so are its prices, and the analysts
read from a script. Everything else is the real app: the indicators, the chart, the gates, the citation checker, the
position sizing and the scoring. If you would not trade stocks at all, come for the toaster.

> *"Insiders are selling the bread while the story is still warm."* &mdash; The Bear, on TOAST

## Meet the panel

| | Who | What they do to your ticker |
|---|---|---|
| 🐂 | **The Bull** | Builds the best honest case for buying, and has to say what would prove it wrong |
| 🐻 | **The Bear** | Short-seller energy: insider sales, dilution, red flags, crowded trades |
| 📐 | **The Quant** | Speaks only in numbers. The only one allowed to propose entry, stop and target |
| 🧾 | **The Auditor** | Old-school value investor. Unimpressed by default |
| 🦅 | **The Macro Hawk** | Paranoid about rates, sectors and what is on the calendar |
| ⚖️ | **The Judge** | Scores the arguments and names who argued best and worst |

Then they cross-examine each other, because one round was too polite.

## Why it is not a yes-machine

```mermaid
flowchart LR
    T([Ticker]) --> S[Live snapshot<br/>computed in Swift]
    S --> P[Five analysts<br/>in parallel]
    P --> X[Cross-examination]
    X --> J[Judge]
    S --> G{Hard gates}
    J --> V{{GO / WAIT / NO-GO}}
    G -- can veto --> V
```

- **No citation, no claim.** Every sentence must point to a data field or a link, or it is deleted before you see it.
- **The model never does the math.** Indicators, reward:risk and position size are plain, tested Swift.
- **The gates win.** Lost too much today? Thin liquidity? Bad reward:risk? NO-GO, however persuasive the Bull was.
- **It keeps score.** History shows each past verdict against what the price did next.

## See it

| Chart with levels, support and earnings | The panel takes sides | The ruling, per scenario |
|:---:|:---:|:---:|
| <img src="docs/media/chart.png" width="260" alt="Candlestick chart with entry, stop and target lines"> | <img src="docs/media/panel.png" width="260" alt="Analyst cards with stance and conviction"> | <img src="docs/media/verdict.png" width="260" alt="WAIT verdict with five scenario rulings"> |

## Plug in your own strategy

Write a few lines of JavaScript on your phone and it gets a seat in the courtroom. Its numbers become facts the
analysts can cite, and it can be given the power to force a NO-GO.

```js
const plugin = { id: "no-chasing", name: "No chasing" };

function evaluate(input) {
  const rsi = input.facts["tech.rsi14"];
  return {
    outcome: rsi > 70 ? "fail" : "pass",
    note: "RSI is " + rsi.toFixed(0),
    metrics: { rsi: rsi }
  };
}
```

Scripts run sandboxed on the device, with no network or file access. Full guide: [docs/ALGORITHMS.md](docs/ALGORITHMS.md).
Built something good? Open a pull request and add it to `Tribunal/Resources/Algorithms`.

## Also in the box

- Live quote, chart, fundamentals, analyst data and news from Financial Modeling Prep.
- Halal screening through [Zoya](https://zoya.finance/api).
- Per-run and daily spend caps on the Claude API, plus a kill switch.
- Read-only by design: no broker connection and no order placement. Research tool, not financial advice.

## Run it with real stocks

- A Mac with Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and iOS 18+.
- Your own API keys. You pay the providers directly.

| Key | Needed for | Where |
|---|---|---|
| FMP | all market data (some endpoints need a paid plan) | https://site.financialmodelingprep.com |
| Claude | the analyst panel | https://platform.claude.com |
| Zoya (optional) | halal screen; the basic plan covers US listings | https://developer.zoya.finance |

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Set your team ID and a bundle ID prefix in that file, then:

```bash
xcodegen generate
open Tribunal.xcodeproj
```

Run on your phone (Developer Mode on) or a simulator. Enter the keys in Settings. They are stored in the iOS Keychain,
never in the source. Tests run offline with ⌘U.

## Before you use it

- **Keys on the device.** The app calls the providers directly from the phone. That is reasonable for a personal build.
  If you distribute it to other people, put a proxy server in front of the providers first; Zoya and Anthropic keys must
  not ship inside an app.
- **Zoya terms.** A personal-use license does not allow publishing Zoya data, so leave it out of screenshots and issues.
  A Zoya sandbox key returns randomized data and the app treats it as not screened.
- **FMP data** is licensed to you. Do not commit real responses recorded with `scripts/record-fixtures.sh` to a public
  fork. The fixtures here are hand-written to the documented format.
- **Employer restrictions (optional).** Copy `Config/employer_policy.example.json` to
  `Tribunal/Resources/employer_policy.json` (gitignored), list your restricted tickers, and run `xcodegen generate`.

## Known limits

- NYSE holidays are hardcoded for 2026 and 2027. Non-US sessions show as unverified.
- The liquidity gate uses dollar volume only, without bid/ask spread.
- 13F holdings and short interest are not fetched.

## Layout

```
Tribunal/Core        networking, keychain, budget, persistence
Tribunal/Analytics   indicators, levels, gates, sizing, algorithms (pure and tested)
Tribunal/Tribunal    agents and judge
Tribunal/Features    screens
Tribunal/Resources   prompts, pricing table, chart, example algorithms
```

`DESIGN.md` is the design spec. `project.yml` is the source of truth for the Xcode project.

## License

MIT, except the branding noted in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
