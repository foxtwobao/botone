# M14 notes — The bot market on the entry (inbox → list → detail → install)

Scope (task_002, the reviewed plan): the HarmonyOS client gets the bot market — an entry in the
inbox's "+" menu, a grouped list, a listing detail page, and install into a chat — against the
existing contract and RPC with zero changes to `packages/contracts`, `apps/api`, web, Expo or
Exact. Feature-map has no harmony face, so it is untouched, as agreed.

**Status: shipped and verified.** Offline gates (harmony codegen, the vitest contract suite 212,
`pnpm checks` 178) all green; both HAPs build clean; the full hypium suite passes 321/321 on the
emulator (including the new 3-case `MarketAgainstFixtureServer`); `smoke.mjs` passes three
consecutive runs after the market step was added; the real-backend walkthrough ran all 8 steps
with screenshots under `docs/screenshots/m14-real-*.jpeg`.

## What ships

| Layer | File | What it does |
| --- | --- | --- |
| decode | `contract/decode-market.ets` | catalog entry, listing, listing-result and install-output views, field-by-field guards; reads `botId`/`installedVersion` as nullable-optional |
| rules | `features/market/market-rules.ets` | pure: the contract's category order, the newer-version flag, the 412 `listing_changed` recognition, the install body `{slug, version}` |
| list | `features/market/MarketPage.ets` | grouped list (personal / engineering / sales / operations, empty groups dropped, server order within a group), Added marks from the answer's `botId`, loading/error/empty states |
| detail | `features/market/MarketBotPage.ets` | header, newer-version banner, description, outcomes, Open / Add bot, the sample through `MarkdownText` (same trust level as a bot message), Adds (skills; routines marked Paused) |
| store | `stores/market-store.ets` | catalog + listing reads through the QueryCache, `start()`/`stop()` on roster signals and foreground, request-id guards |
| entry | `features/inbox/InboxPage.ets` | the "+" menu's second item `Get a bot` (harmony-strings, no catalog msgid); the "+" accessible label is the catalog's `Add` msgid |
| routing | `pages/Index.ets`, `features/chat/thread-route.ets` | `market` and `marketBot` destinations; `slug?: string` on `ThreadRoute`; install lands the chat via `stack.clear()` + push (the share-target shape) |
| refactor | `contract/decode.ets`, `decode-models.ets`, `decode-voice.ets` | `readOptionalText` hoisted to the shared decode module (was duplicated in two files) |
| fixture | `scripts/market-fixture.mjs` | catalog/get/install routes plus `/__marketControl` (`failReads`, `bump`); install records into the roster; mounted by `spike-sse-server.mjs` |
| tests | `contract/decode-market.test.ts`, `contract/snapshots/marketplace-*.json` (6), `ohosTest Market.test.ets`, `scripts/contract-manifest.ts`, `smoke.mjs` | 7 vitest cases pinning the decoders and rules to the real contracts; 6 layer-1 snapshots with projection assertions; 7 device cases (read, install idempotent, 412 changed, re-read updates the retry, refused version stays un-submittable through a failed re-read, failed re-read clears the rows, hold release drops the scope and stops signal re-reads); a smoke pass over entry → list → detail → install → chat |

## Copy and i18n (plan §8, plus the owner's ruling)

Only 8 of the plan's 21 msgids exist in the shared catalog (Get a bot's placeholder aside). The
market's strings split two ways, per the ruling: `harmony-strings.ets` carries the fourteen with
no catalog msgid — `GET_A_BOT` (the "+" menu's second item; the owner ruled it says "Get a bot",
the action, not the destination) and the thirteen market strings (`Bot market`, `Add bot`,
`Engineering`, `Sales`, `Operations`, `No bots on the market yet.`, `Could not load the market`,
`Could not load the bot`, `Could not add the bot`, `A newer version of this bot is available.`,
`What you get`, `Demo data, not your real content.`, `This bot was just updated. Check it
again.`). Those render verbatim: the pages reference the constants directly, never through `t()`,
since the catalog has no msgid for them to translate. The eight that DO have msgids stay `t()`
calls: 个人 (`Personal`), 已添加 (`Added`), 打开 (`Open`), 已暂停 (`Paused`), 添加 (`Add`),
返回 (`Back`), 重试 (`Retry`), and 将添加 (`Adds`) — those render translated today. The
`contract/i18n-market-strings.test.ts` case pins the split: no harmony-strings constant may
duplicate a catalog msgid, and no market page may pass a harmony-strings constant through `t()`
(a source-text scan over the market pages holds both directions).
`smoke.mjs` matches the English-only `Get a bot`.

## Two bugs found by the real-backend walkthrough (both fixed)

1. **The install's navigation silently did nothing.** `onSaved` read the handoff ids from
   `marketStore.listing.botId`, but nothing re-reads the listing before `onSaved` runs, so the
   page still saw `botId: null` and returned early — the install landed but the user stayed on
   the detail page. The fix reads the ids from the install answer itself (`decodeMarketInstallOutput`
   in `save`), which is the only fresh source at that point.
2. **After a `listing_changed` refusal the retry kept failing with 412.** The page's `@Builder`
   passes `marketStore.listing` as a snapshot parameter, and the button's `onTap` sent the
   version from that stale snapshot even after the re-read updated the store — the install kept
   sending the version the server had moved past. The fix reads the live store value in `onTap`.

## Known gaps (deliberate, plan §14)

- Installed bots' routines stay paused and their apps stay disconnected; the HarmonyOS client
  cannot turn them on yet — the detail page marks routines Paused and the intro's placeholder
  block renders as the one-line "This content is not supported on this device yet." Turn them on
  from web or Expo for now; the follow-up PR renders `app_connect` / `import_setup` cards.
- Install sends no roster signal server-side (upstream gap 1, untouched here): other sessions of
  the same account learn about a new bot on their next signal, same as web and Expo today.
- No Works-with group, no routine schedules, no search — the plan's deliberate cuts.

## Device-test coverage boundary (the hypium headless facility)

The `MarketAgainstFixtureServer` cases run headless on the emulator and cannot drive ArkUI
components: no real button renders, no `disabled` state is observed, and no Retry control is
tapped. What the 412 case (`a_refused_version_stays_un_submittable_until_a_read_confirms_a_fresh_one`)
actually covers is the page's own logic one layer below the UI: the install runs in a
`SaveController` built exactly like `MarketBotPage`'s (same save body and decoder, same
`onFailed` handler), and every "tap" goes through `market-rules.installTapDecision`, the pure
gate the page's `onTap` also runs, so a refused version cannot pass it. The fixture server's
`/__state.streams` count confirms the server accepted the roster stream in the hold-release case,
not just that the client-side stream object exists. What only the manual walkthrough (and
`smoke.mjs`, layout-driven) covers: the button actually disabling while `listingLoading ||
listingStale`, the Retry control rendering and its `onTap` firing, and the changed/error copy
appearing on screen.

## Verification recipe (this machine)

```bash
# gates (repo root)
pnpm --filter @rakazo/harmony harmony:codegen
HARMONY_UPDATE_SNAPSHOTS=1 pnpm exec vitest run apps/harmony/contract   # once, then without the flag
pnpm exec biome check --write <changed .ts/.mjs>
pnpm checks

# build + install (apps/harmony)
export DEVECO_CLI_CLT_PATH="$HOME/harmonyos26/command-line-tools"
devecocli signature generate --force    # writes build-profile.json5 — restore before committing
devecocli build clean && devecocli build && devecocli build --modules entry@ohosTest
git checkout -- build-profile.json5
hdc install entry/build/default/outputs/default/entry-default-signed.hap
hdc install entry/build/default/outputs/ohosTest/entry-ohosTest-signed.hap

# device tests
node scripts/spike-sse-server.mjs 8787 &   # plus a second instance on 8788 for the full suite
node scripts/smoke.mjs && node scripts/smoke.mjs
hdc shell aa test -b com.botone.app -m entry_test -s unittest OpenHarmonyTestRunner -s timeout 90000

# real backend: `API_PORT=3110 pnpm dev` from the repo root with a .env (DATABASE_URL must be the
# migration owner `rakazo:rakazo@127.0.0.1:54318/rakazo`, not the runtime role), then
# `DATABASE_URL=<same> pnpm --filter @rakazo/api marketplace:seed --publish` (the seed script does
# not load .env). The emulator reaches the host at 10.0.2.2. The listing_changed step bumps the
# row AND its listing JSON version in one SQL (the server compares the JSON).
```

Emulator notes for whoever runs this next: the smoke's UI assertions are layout-driven now (the
login form's fields are found by node, the inbox avatar is found relative to the Archived link);
`devecocli ui layout --format json` appends a "New cli version" notice after the JSON, so
anything parsing it must cut at the last bracket (the smoke does). A Back keypress exits the app
when no keyboard is up — fold the keyboard only when a field holds focus.
