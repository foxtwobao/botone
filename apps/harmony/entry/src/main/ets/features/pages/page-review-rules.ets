// B14 page review rules ported from packages/core/src/pages/review.ts. Contract tests diff against core.

import type { LiveMessage } from '../../thread/thread-snapshot';

export interface PageSectionAnchorView {
  section: string;
  sectionOccurrence?: number;
}

export interface PageReviewCommentView {
  version: number;
  mine: boolean;
  resolvedAt: string | null;
  section: string;
  sectionOccurrence?: number;
  revisionStatus: string | null;
  revisionId: string | null;
}

export interface PageReviewSummaryView {
  owner: boolean;
  version: number;
  currentVersion: number;
  canRequestRevision: boolean;
}

export interface PageShownView {
  code: string;
  images: Record<string, string>;
  version: number;
}

export interface PageReviewSourceView {
  owner: boolean;
  version: number;
  currentVersion: number;
  code: string;
  images: Record<string, string>;
}

export interface PageReviewContentInput {
  page: PageReviewSourceView | null;
  showingDraft: boolean;
  draft: PageShownView | null;
  reported: PageReviewSectionsView | null;
}

export interface PageReviewSectionsView {
  version: number;
  sections: PageSectionAnchorView[];
}

export interface PageReviewContentView {
  shown: PageShownView | null;
  sections: PageSectionAnchorView[];
}

export function pageReviewContent(input: PageReviewContentInput): PageReviewContentView {
  const empty: PageSectionAnchorView[] = [];
  if (input.page === null) return { shown: null, sections: empty };
  if (input.showingDraft) {
    const draft = input.draft;
    if (!input.page.owner || draft === null) return { shown: null, sections: empty };
    const shown: PageShownView = {
      code: draft.code, images: draft.images, version: input.page.version,
    };
    return { shown: shown, sections: empty };
  }
  const shown: PageShownView = {
    code: input.page.code, images: input.page.images, version: input.page.version,
  };
  const sections = input.reported !== null && input.reported.version === input.page.version
    ? input.reported.sections : empty;
  return { shown: shown, sections: sections };
}

export interface PageCommentActionsView {
  canResolve: boolean;
  canAsk: boolean;
  draftId: string | null;
}

export function pageCommentActions(
  page: PageReviewSummaryView,
  comment: PageReviewCommentView,
): PageCommentActionsView {
  const canResolve = page.owner || comment.mine;
  const revision = comment.revisionStatus ?? null;
  const canRevise = page.canRequestRevision && comment.version === page.version
    && page.version === page.currentVersion && comment.resolvedAt === null;
  const canAsk = canResolve && canRevise
    && (revision === null || revision === 'failed' || revision === 'cancelled');
  const draftId = page.owner && canRevise && revision === 'ready' ? comment.revisionId ?? null : null;
  return { canResolve: canResolve, canAsk: canAsk, draftId: draftId };
}

export interface PageCommentDraftView {
  version: number;
  section: string;
  sectionOccurrence: number | undefined;
  body: string;
}

export interface PageCommentSubmissionView {
  version: number;
  section: string;
  sectionOccurrence: number | undefined;
  body: string;
  submissionId: string;
}

export function pageCommentSubmission(
  draft: PageCommentDraftView,
  previous: PageCommentSubmissionView | null,
  newId: () => string,
): PageCommentSubmissionView {
  const section = draft.section.trim();
  const body = draft.body.trim();
  if (previous !== null && previous.version === draft.version && previous.section === section
    && previous.sectionOccurrence === draft.sectionOccurrence && previous.body === body) {
    return previous;
  }
  return {
    version: draft.version, section: section, sectionOccurrence: draft.sectionOccurrence,
    body: body, submissionId: newId(),
  };
}

export interface PageSectionChoiceView {
  value: string;
  label: string;
  anchor: PageSectionAnchorView;
}

export function pageSectionChoices(sections: PageSectionAnchorView[]): PageSectionChoiceView[] {
  const repeated: string[] = [];
  for (const item of sections) {
    const occurrence = item.sectionOccurrence ?? 0;
    if (occurrence > 0 && repeated.indexOf(item.section) < 0) repeated.push(item.section);
  }
  const choices: PageSectionChoiceView[] = [];
  for (const anchor of sections) {
    const occurrence = anchor.sectionOccurrence ?? 0;
    const label = repeated.indexOf(anchor.section) >= 0
      ? `${anchor.section} (${occurrence + 1})` : anchor.section;
    const value = JSON.stringify([anchor.section, anchor.sectionOccurrence]);
    choices.push({ value: value, label: label, anchor: anchor });
  }
  return choices;
}

export interface PageCommentTargetView {
  anchor: PageSectionAnchorView | undefined;
  prefix: string;
  maxLength: number;
}

export interface PageRefView {
  id: string;
  title: string;
}

export interface PageCitationView {
  page: PageRefView;
  anchor: PageSectionAnchorView;
  text: string;
  comment?: string;
}

export function citationKey(citation: PageCitationView): string {
  return JSON.stringify([
    citation.page.id, citation.anchor.section, citation.anchor.sectionOccurrence, citation.text,
  ]);
}

/** Keep every page-authored line inside the quote, including blank lines. */
export function quotePageContent(text: string): string {
  return text.replace(/\r\n?|[\u2028\u2029]/g, '\n').replace(/^/gm, '> ');
}

/** A Markdown link naming the page, to `page:<id>` unless given where it goes. */
export function pageLink(page: PageRefView, href: string = `page:${page.id}`): string {
  const title = page.title.replace(/[\r\n\u2028\u2029]+/g, ' ').replace(/[\\[\]]/g, '\\$&');
  return `[${title}](${href})`;
}

export function pageCitationText(citations: PageCitationView[], pageId?: string): string {
  const parts: string[] = [];
  for (const citation of citations) {
    const source = citation.page.id === pageId
      ? citation.anchor.section : `${pageLink(citation.page)} · ${citation.anchor.section}`;
    const quoted = quotePageContent(`${source}\n${citation.text}`);
    const comment = citation.comment !== undefined ? citation.comment.trim() : '';
    parts.push(comment.length > 0 ? `${quoted}\n\n${comment}` : quoted);
  }
  return parts.join('\n\n');
}

export interface PageSelectionView {
  anchor: PageSectionAnchorView;
  text: string;
}

export interface PageCommentDraftInput {
  sectionValue: string;
  sectionName: string;
  body: string;
  sections: PageSectionAnchorView[];
  selection: PageSelectionView | null;
}

export interface PageCommentDraftState {
  choices: PageSectionChoiceView[];
  anchor: PageSectionAnchorView | undefined;
  prefix: string;
  maxLength: number;
  ready: boolean;
}

/** Where a comment goes and what it carries (chat-ui usePageComment's derived state). */
export function pageCommentDraftState(input: PageCommentDraftInput): PageCommentDraftState {
  const choices = pageSectionChoices(input.sections);
  let selected: PageSectionAnchorView | undefined = undefined;
  for (const choice of choices) {
    if (choice.value === input.sectionValue) selected = choice.anchor;
  }
  const typed: PageSectionAnchorView = { section: input.sectionName };
  const target = pageCommentTarget(input.selection, choices.length > 0 ? selected : typed);
  const section = target.anchor !== undefined ? target.anchor.section.trim() : '';
  return {
    choices: choices, anchor: target.anchor, prefix: target.prefix, maxLength: target.maxLength,
    ready: section.length > 0 && input.body.trim().length > 0,
  };
}

export function pageCommentTarget(
  selection: PageSelectionView | null,
  anchor: PageSectionAnchorView | undefined,
): PageCommentTargetView {
  const prefix = selection !== null ? `“${selection.text}”\n\n` : '';
  return {
    anchor: selection !== null ? selection.anchor : anchor,
    prefix: prefix,
    maxLength: 4000 - prefix.length,
  };
}

export interface PageReplyView {
  text: string;
  replyToMessageId?: string;
}

/** Resolve the latest persisted card at send time. Page ids never enter the editable draft. */
export function pageReply(text: string, messages: LiveMessage[], page?: PageRefView,
  chosen?: string): PageReplyView {
  if (page === undefined || chosen) return { text: text };
  for (let index = messages.length - 1; index >= 0; index--) {
    const message = messages[index];
    if (message.id.includes(':')) continue;
    for (const block of message.blocks) {
      if (block['kind'] === 'page' && block['pageId'] === page.id) {
        return { text: text, replyToMessageId: message.id };
      }
    }
  }
  return { text: `${quotePageContent(pageLink(page))}\n\n${text}` };
}
