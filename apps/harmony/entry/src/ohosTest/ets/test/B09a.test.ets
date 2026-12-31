import { describe, expect, it } from '@ohos/hypium';
import type { BotView } from '../../../main/ets/contract/decode';
import { buildInboxRows, inboxRowRenderKey } from '../../../main/ets/features/inbox/inbox-organization';
import type { InboxSpaceView } from '../../../main/ets/features/inbox/inbox-organization';
import { moveBotWithinSpace } from '../../../main/ets/features/inbox/inbox-reorder';
import { buildSearchResults, searchPreviewParts } from '../../../main/ets/features/search/search-rules';
import type { SearchHitView } from '../../../main/ets/features/search/search-rules';
import { parseSavedThread, savedChatsScopeKey, savedThreadSnapshot } from '../../../main/ets/features/inbox/saved-chats-rules';
import type { SavedChatsScope } from '../../../main/ets/features/inbox/saved-chats-rules';
import { sha256Hex } from '../../../main/ets/features/inbox/sha256';
import type { LiveMessage, ThreadSnapshot } from '../../../main/ets/thread/thread-snapshot';
import { appendNewerThreadPage, openThreadWindow, threadWindowMessages, threadWindowSnapshot } from '../../../main/ets/thread/thread-paging';

function bot(id: string, pinned: boolean = false): BotView {
  return { id, name: id, color: '#000000', pinned, unread: false, preview: `Falcon ${id}`,
    status: 'idle', updatedAt: '2026-01-01T00:00:00.000Z', snoozedUntil: null, autoSpeak: false,
    spaceId: 'space-a', sectionId: null };
}

function space(bots: BotView[]): InboxSpaceView {
  return { id: 'space-a', name: 'Personal', isDefault: true, hasContent: true, hasGuests: false,
    canDelete: false, botCount: bots.length, bots, groups: [], botSections: [] };
}

function message(seq: number): LiveMessage {
  return { id: `m${seq}`, threadId: 'thread-a', seq, role: 'bot',
    blocks: [JSON.parse(`{"kind":"text","text":"message ${seq}"}`) as Record<string, Object>],
    createdAt: '2026-01-01T00:00:00.000Z' };
}

function snapshot(messages: LiveMessage[]): ThreadSnapshot {
  return { threadId: 'thread-a', cursor: 100, olderCursor: null, messages, run: null, activeRuns: [] };
}

export default function b09aTest() {
  describe('B09aRules', () => {
    it('search_routes_and_highlights_real_hits', 0, () => {
      const hit: SearchHitView = { kind: 'routine', botId: 'bot-a', botName: 'Alpha', title: 'Daily',
        snippet: 'Falcon', routineId: 'routine-a' };
      const rows = buildSearchResults([space([bot('bot-a')])], 'Falcon', [hit]);
      expect(rows[0].route.spaceId).assertEqual('space-a');
      expect(rows[1].route.routineId).assertEqual('routine-a');
      expect(searchPreviewParts('Falcon and falcon', 'falcon').filter((part) => part.match).length).assertEqual(2);
    });

    it('pinned_reorder_and_forward_window_merge', 0, () => {
      const model = space([bot('a', true), bot('b', true)]);
      expect(moveBotWithinSpace(model, 'a', 1, 0)?.botIds.join(',')).assertEqual('b,a');
      const changing = bot('changing');
      const beforeKey = inboxRowRenderKey(buildInboxRows([space([changing])], new Set<string>(), 'space-a', 0, null)[0]);
      changing.unread = true;
      const afterKey = inboxRowRenderKey(buildInboxRows([space([changing])], new Set<string>(), 'space-a', 0, null)[0]);
      expect(beforeKey === afterKey).assertEqual(false);
      const latest = snapshot([message(90), message(91), message(96)]);
      const around = snapshot([message(89), message(90), message(91)]);
      const opened = openThreadWindow(latest, around);
      expect(opened.newerCursor).assertEqual(91);
      const retained = threadWindowSnapshot(opened, snapshot([message(96)]));
      expect(threadWindowMessages(retained!.messages, opened.newerCursor).map((row) => row.id).join(',')).assertEqual('m89,m90,m91');
      const next = appendNewerThreadPage(opened, snapshot([message(91), message(92), message(93), message(94), message(95), message(96)]));
      expect(next.newerCursor).assertNull();
      expect(next.snapshot.messages.map((row) => row.id).join(',')).assertEqual('m89,m90,m91,m92,m93,m94,m95,m96');
    });

    it('forward_gap_coverage_progresses_without_visible_rows_then_stops', 0, () => {
      const start = openThreadWindow(snapshot([message(100), message(101)]), snapshot([message(10)]));
      const first = appendNewerThreadPage(start, snapshot([]), 79);
      expect(first.newerCursor).assertEqual(10);
      expect(first.probeSeq).assertEqual(80);
      const stalled = appendNewerThreadPage(first, snapshot([]), 79);
      expect(stalled.stalled).assertTrue();
      const joined = appendNewerThreadPage(first, snapshot([message(100), message(101)]), 101);
      expect(joined.newerCursor).assertNull();
    });
    it('snapshot_scope_and_secret_redaction_survive_reopen', 0, () => {
      expect(sha256Hex(new Uint8Array(0))).assertEqual('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      const scope: SavedChatsScope = { namespace: 'ns', apiBase: 'http://fake', userId: 'user-a', spaceId: 'space-a' };
      const secret = JSON.parse('{"kind":"ask","input":"secret","text":"Question","credential":"hidden","answer":"hidden"}') as Record<string, Object>;
      const original = snapshot([message(1)]);
      original.botId = 'bot-a';
      original.messages[0].blocks = [secret];
      const saved = savedThreadSnapshot(original);
      expect(saved.messages[0].blocks[0]['credential']).assertUndefined();
      const envelope = JSON.stringify({ version: 2, key: savedChatsScopeKey(scope, 'bot:bot-a'), snapshot: saved });
      expect(parseSavedThread(envelope, scope, 'bot:bot-a')?.messages.length).assertEqual(1);
      const otherSpace: SavedChatsScope = { namespace: 'ns', apiBase: 'http://fake', userId: 'user-a', spaceId: 'space-b' };
      expect(parseSavedThread(envelope, otherSpace, 'bot:bot-a')).assertNull();
    });
  });
}
