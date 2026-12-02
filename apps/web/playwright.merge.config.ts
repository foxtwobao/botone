// Merge-only config for `playwright merge-reports -c` in .github/workflows/playwright.yml: the
// CI runner pool can mix machines, and blob reports then record different absolute rootDirs,
// which merge-reports refuses to combine. This config sets the merge rootDir to this checkout's
// e2e dir so mixed-machine reports combine. Exported as a plain object so it needs no resolved
// @playwright/test import on the merge machine.
export default { testDir: "./e2e" };
