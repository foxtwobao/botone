// The SpaceChangeKind values the notification stream forwards (the contracts enum, pinned by
// snapshot). Pure, so the contract test checks the list without the stream.

export const SPACE_CHANGE_KINDS: string[] = [
  'computerUpdates', 'deploymentModel', 'runs', 'routines', 'meetings', 'artifacts', 'meetingCalendar',
  'pages', 'nativeCalendar', 'preferences', 'botTemplates', 'collections', 'pins', 'integrationInventory',
];

export function isSpaceChangeKind(type: string): boolean {
  return SPACE_CHANGE_KINDS.includes(type);
}
