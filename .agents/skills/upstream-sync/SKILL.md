---
name: upstream-sync
description: Checklist for syncing the botone fork from the rakazo upstream - re-verify the pnpm-workspace pins, per-page catalogs, ratchet baselines and harmony fixtures after a sync, and gate the merge on the fork-tests workflow. Use after merging upstream, when CI turned red following a sync, or when asked to sync from upstream.
---

# Upstream sync checklist

A sync that passes the merge can still turn CI red: upstream does not know about the fork's
pins, per-page catalogs, ratchet history or fixtures. Work through every section before pushing,
not only the one that bit you last time. The fork's PR `ci` runs only the lightweight jobs (the
full suites run on main pushes, and upstream's Depot PR runner is not configured here), so the
PR suite (excludes the Postgres journeys) is what the `Tests (fork PR gate)` workflow
(`.github/workflows/fork-tests.yml`) runs on pull requests. Merge only after that workflow is green.

## 1. Workspace pins still converge

After `pnpm install`, check `pnpm-workspace.yaml` `overrides` still pins both:

- `"@babel/core@>=7.29.13 <8": 7.29.13` — collapses the babel peer variants so `@lingui/core`
  has one instance instead of two. Keys starting with `@` must stay quoted in YAML.
- `yaml@>=2 <2.9.1: 2.9.1` — unifies the vite peer so `vitest` stays a single instance.

If upstream bumped a pinned package, move the pin and keep the comment above it accurate.
`scripts/checks/lockfile-single-instance.test.mjs` fails when either package gains instances.

## 2. Per-page catalogs still complete

If upstream touched the locale list (`AppLocaleSchema` in `packages/contracts/src/account/preferences.ts`,
re-exported as `UI_LOCALES` from `apps/web/src/lib/locale/ui-locale.ts`; `lingui.config.ts` at the repo
root), every language needs a `messages.po` in each fork catalog split by page (for example
`apps/web/src/pages/model-account/locales/`). Verify with
`pnpm exec vitest run apps/web/src/pages/model-account/catalogs.test.ts`.

## 3. New upstream ratchets

Run `pnpm checks` locally. A violation a sync just introduced usually points at fork-only code
upstream never saw: `admin-ui-only-in-admin-pages` once tripped on the fork's
`ModelAccountSettings.tsx`. Fix the fork code, not the baseline.

## 4. Harmony fixture drift

If catalog msgids drifted (an upstream string change shifts the ids), regenerate with
`HARMONY_UPDATE_FIXTURES=1 pnpm exec vitest run apps/harmony/contract` and commit the refreshed
`apps/harmony/contract/fixtures/icu.json`.

## 5. Two dependency-security gates, not one

A sync that changes a dependency version must clear both gates before pushing:

- `pnpm audit --audit-level high` — governed by `auditConfig.ignoreGhsas` in `pnpm-workspace.yaml`.
- `dependency-review-action` in `.github/workflows/security.yml` — diffs the PR against fork `main` and has no knowledge of pnpm's ignore list. A package that moves to a version with open high advisories fails here even when `pnpm audit` passes, because the base had a clean version (v0.18.0 sync: tar 8.0.2 → upstream's 7.5.22 re-introduced seventeen highs).

When both cannot pass with upstream's version, keep the fork pin that clears the advisories (see the tar pin's rationale) and expect that pin line to conflict again on the next sync. A local `gh api` replay of the diff cannot fully reproduce the action; treat a version change on a package with open advisories as a CI risk and say so in the PR.

## 6. File-triggered native workflows and runner placement

A sync that touches `apps/mobile` or `apps/desktop` lights up workflows that rarely run on
the fork (iOS Simulator build, the Native computer matrix). When one fails or behaves oddly
right after a sync, verify before attributing it to the sync:

- Check the workflow file was not changed by the sync: `git log <merge-base>..upstream/main --
  .github/workflows/<file>`. The `xcode-27` requirement and job definition in
  `mobile-ios-simulator.yml` predate the v0.18.0 sync and are byte-identical to upstream.
- Job placement between a GitHub-hosted image and a self-hosted runner registered with the
  same label (e.g. `xcode-27`) is a race the hosted pool usually wins. A self-hosted runner
  that grabbed one job and then sees no dispatches is not broken; it just lost later races.
  If the Mac should reliably take these jobs, that needs a dedicated label plus a workflow
  edit (`runs-on: [<image>, <dedicated-label>]`) as a deliberate fork change, not a sync fix.
- Self-hosted Mac runners need an `/Applications/Xcode_<major>.app` path to satisfy the
  workflow's `ls -d /Applications/Xcode_*.app` check; the App Store's `Xcode.app` does not
  match the glob (a symlink named for the version works).
- Runners that share one macOS user share pnpm's store: two concurrent
  jobs corrupt the store (`ENOTEMPTY` rmdir, `Failed to write cafs`, every optional
  dependency dropped). `setup-workspace` pins per-runner `PNPM_HOME`,
  `NPM_CONFIG_STORE_DIR` and the pnpm/action-setup `dest` (`~/setup-pnpm-$RUNNER_NAME`)
  on non-Linux; keep that divergence on syncs. A shared default `~/setup-pnpm` is not
  safe: one job's stale-home cleanup deletes it while another job is self-installing
  pnpm into it (ENOENT `uv_cwd`).
- The iOS build step pipes xcodebuild through `| tail -n 200`, so the log stays silent for
  the whole compile (30-60 minutes cold) and then prints. A silent log is not a stuck job:
  do not cancel it manually; wait for completion or the 90-minute job timeout. Cancelled
  builds restart from scratch.

## 7. Close out

Run the PR test suite (excludes the Postgres journeys) and `pnpm checks` locally, push the branch,
open a PR on the fork, and wait for the `Tests (fork PR gate)` workflow to go green before merging.
Never merge on the strength of the lightweight PR `ci` alone.
