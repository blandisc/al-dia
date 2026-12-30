<p align="center">English · <a href="README.es.md">Español</a></p>

<p align="center">
  <img src="Centavo/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="Spendiem app icon">
</p>

<h1 align="center">Spendiem</h1>
<p align="center">The app folder and Xcode project keep the name Centavo.</p>
<p align="center"><strong>Know where your money goes.</strong></p>
<p align="center">A spending journal for iPhone. No spreadsheet, no bank login.</p>
<p align="center">iOS 26+ · SwiftUI · Spanish & English</p>

<p align="center">
  <img src="docs/showcase/today.png" width="235" alt="Today: daily spending allowance and spending categories">
  <img src="docs/showcase/charges.png" width="235" alt="Calendar with upcoming and paid charges">
  <img src="docs/showcase/wallet.png" width="235" alt="Guided Apple Wallet automation setup">
</p>
<p align="center"><sub>Separate examples with sample data. The Wallet guide shows iOS 26.</sub></p>

## Spend with clarity

Spendiem answers a simple question: **how much can I spend today?** Set a monthly budget and it gives you one number for the day. The interface feels like a paper receipt: brass accents, dark surfaces, monospaced typography and native iOS controls.

- **Today's allowance.** Understand what you can spend now, based on your budget, previous spending and remaining days.
- **Charges, before they land.** Rent, subscriptions and anything else that repeats live in one list and on the calendar. With a monthly budget, what's still to come this month is set aside from today's allowance.
- **Your month at a glance.** Switch between the ticket-style view and calendar, explore past months, and see spending and upcoming charges by day, and spending by category. Other currencies remain separate.
- **Capture with less friction.** Log Wallet payments with an Apple Shortcuts automation, and add cash and everything else by hand.
- **Make it yours.** Set budgets, manage payment methods, remember categories by merchant, and ask Siri how much you've spent or have left.
- **Keep control of your data.** On-device SwiftData storage, CSV export and an optional password-protected backup to a chosen folder. Sync through your private iCloud is optional.

## How Apple Wallet capture works

The public source archive excludes the signed shortcut. If you don’t see “Add to Shortcuts”, use the in-app step-by-step guide.

- **iOS 27.** Add the shortcut and enable the included automation. Remove the old Transaction automation for this app if present. With both enabled, a purchase may be logged twice.
- **iOS 26.** Create an automation for contactless payments in Apple Shortcuts, and connect the amount and the merchant to **Log Expense**.

Then pay as usual: Spendiem logs the expense on your iPhone.

Spendiem doesn't connect to your bank, and some payments may not come through: add those yourself with **+**.

## How repeating charges work

Turn on **Repeats** for an expense and choose how it is logged:

- **On its own.** For rent, cash or transfers. Spendiem logs it on its date.
- **When my payment arrives.** For cards in Wallet. Spendiem matches the payment to the charge, and asks when the match isn't clear.

Spendiem doesn't cancel subscriptions. **Stop repeating** only removes a charge from the app.

## Built with native Apple technologies

| Area | Implementation |
| --- | --- |
| Interface | SwiftUI, native iOS controls, a receipt-inspired design system |
| Persistence | SwiftData; optional private iCloud synchronization |
| Automation | App Intents, Apple Shortcuts and Siri |
| App structure | Tested, UI-independent spending and budgeting logic in `CentavoCore` |
| Project and CI | XcodeGen, GitHub Actions, package and app builds, simulator UI tests |

## Build from source

Requires macOS, Xcode 27, XcodeGen and an iOS 26+ deployment target.

```bash
brew install xcodegen
Tools/verify.sh
```

The verification script checks the core package and generates and builds the iOS project. Linux supports the package checks only:

```bash
Tools/verify.sh package
```

Set `CENTAVO_TEAM` to your team ID for signing. To install, also set `CENTAVO_IPHONE` to your iPhone’s UDID.

A paid Apple Developer account is needed for the standard signing configuration with iCloud. A free account can use the alternative entitlement configuration (shared Keychain only, without iCloud or App Group), keeping expenses on the device:

```bash
xcodebuild -scheme Centavo -configuration Release -destination "platform=iOS,id=$CENTAVO_IPHONE" -allowProvisioningUpdates DEVELOPMENT_TEAM="$CENTAVO_TEAM" CODE_SIGN_ENTITLEMENTS=Centavo/CentavoGratis.entitlements build
```

The entitlement override applies to the app and widget targets, which share the Keychain group. CI verifies the package and app build on pushes to `main` and pull requests; simulator UI tests run on pushes to `main`.

## Repository guide

| Directory | Responsibility |
| --- | --- |
| `Centavo/` | App, SwiftData models and App Intents |
| `Centavo/Theme/` | Design system and shared visual elements |
| `CentavoWidgets/` | Widgets |
| `Packages/CentavoCore/` | Money, categories, budgets, calendar, CSV and capture logic |
| `docs/` | Product decisions, design and research |
| `project.yml` | XcodeGen configuration |

## License

Copyright © 2026 Fernando Iracheta Garcés. The code is available for noncommercial use under the [PolyForm Noncommercial License 1.0.0](LICENSE.md). The name and the icon are not included; see [NOTICE.md](NOTICE.md).

<p align="center"><sub>Built for everyday life.</sub></p>
