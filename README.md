# Tribunal

An iOS research terminal. Type a ticker and a panel of adversarial AI analysts argues about it, then a judge returns
GO, WAIT or NO-GO. Indicators, levels, position sizing and hard gates are computed in Swift, not by the model.

It is read-only: no broker connection and no order placement. Research tool, not financial advice.

## What it does

- Live quote, chart, fundamentals, analyst data and news from Financial Modeling Prep.
- Five Claude analysts plus a judge, with citation checking and per-run and daily spend caps.
- Deterministic gates that the model cannot override.
- Halal screening through [Zoya](https://zoya.finance/api).
- Your own algorithms in JavaScript, added from the app. See [docs/ALGORITHMS.md](docs/ALGORITHMS.md).

## Requirements

- A Mac with Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and iOS 18+.
- Your own API keys. You pay the providers directly.

| Key | Needed for | Where |
|---|---|---|
| FMP | all market data (some endpoints need a paid plan) | https://site.financialmodelingprep.com |
| Claude | the analyst panel | https://platform.claude.com |
| Zoya (optional) | halal screen; the basic plan covers US listings | https://developer.zoya.finance |

## Build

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

`CLAUDE.md` is the design spec. `project.yml` is the source of truth for the Xcode project.

## License

MIT, except the branding noted in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
