// B10: what Settings says about this account's access to the server's shared settings (i18n
// account/server-admin.ts with core shellQuote): a plain title for those who have it or only
// need to verify, and the one command the others hand to their server operator.
import type { ServerAdminSetupView } from '../../contract/decode';
import { t } from '../../i18n/i18n';

export interface ServerAdminCopyView {
  title: string;
  detail: string;
  action: string;
  instructions: string;
  /** The command to run; empty unless this account can grant itself the access. */
  command: string;
}

/** `'` closes the quote, `"'"` is a quoted apostrophe, `'` opens it again (core shellQuote). */
const QUOTED_APOSTROPHE: string = '\'"\'' + '"\'' ;

/** POSIX single-quoting: the value stays one argument whatever it contains. */
export function shellQuote(value: string): string {
  return `'${value.replaceAll("'", QUOTED_APOSTROPHE)}'`;
}

function copy(title: string): ServerAdminCopyView {
  return { title: title, detail: '', action: '', instructions: '', command: '' };
}

export function serverAdminCopy(setup: ServerAdminSetupView, email: string): ServerAdminCopyView {
  if (setup.role === 'admin') {
    return copy(t("You're a server admin"));
  }
  if (setup.role === 'verify') {
    return copy(t('Verify your email to activate server admin access.'));
  }
  const first: boolean = setup.role === 'unconfigured';
  const view: ServerAdminCopyView = {
    title: first ? t('No server admin configured') : t("You're not a server admin"),
    detail: first
      ? t('An admin can set up chat apps and the default model for everyone.')
      : t('Ask your server operator for access to shared settings.'),
    action: first ? t('Set up admin') : t('How to get access'),
    instructions: setup.needsVerification
      ? t('Verify your email first. Then run this in the API container and reload Settings.')
      : t('Run this in the API container and reload Settings.'),
    command: `${setup.standalone ? 'sh /run/rakazo-secrets/start ' : ''}`
      + `node dist/cli/admin.js server-admin grant ${shellQuote(email)}`,
  };
  return view;
}
