// The text surfaces of a message bubble (MessageBubble): a bot's markdown tree rendered as the
// mobile bubble renders it (headings, lists, quotes, fenced code with copy, links, tables), and a
// person's plain text with @Name mentions and links.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { parseMarkdown } from '../../thread/markdown-lite';
import { inlineRuns } from './markdown-runs';
import type { TextRun } from './markdown-runs';
import type { MdNode } from '../../thread/markdown-types';
import { userTextRuns } from '../../thread/message-mentions';
import type { UserMentionTarget, UserTextRun } from '../../thread/message-mentions';
import { sanitizeMarkdownUrl } from '../../thread/message-links';
import { app } from '../../app/app-state';
import { putClipboard } from './bubble-clipboard';

/** Where a link opens, or empty when it opens nothing: only the schemes the app may follow. */
function openableHref(href: string): string {
  return sanitizeMarkdownUrl(href) ?? '';
}

/** A heading's size as a multiple of the body text's: H1 to H4, and H5/H6 as H4. */
function headingScale(level: number): number {
  return level <= 1 ? 1.4 : level === 2 ? 1.25 : level === 3 ? 1.12 : 1;
}

/* ------------------------------- markdown tree rendering ------------------------------- */

/** One node's inline children as a Text of styled Spans (flat runs: Span takes no children). */
@ComponentV2
struct InlineRuns {
  @Param node: MdNode | null = null;
  @Param color: string = '';
  @Param fontSize: number = 15;
  /** The weight unmarked runs take (headings draw bold or semibold). */
  @Param weight: FontWeight = FontWeight.Normal;

  build() {
    Text() {
      ForEach(this.node === null ? [] : inlineRuns(this.node), (run: TextRun): void => {
        Span(run.text)
          .fontColor(run.href !== '' ? appearance.tokens().link : this.color)
          .fontSize(run.code ? this.fontSize - 1 : this.fontSize)
          .fontWeight(run.bold ? FontWeight.Bold : this.weight)
          .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
          .decoration(run.strike
            ? { type: TextDecorationType.LineThrough, color: this.color }
            : { type: run.href !== '' ? TextDecorationType.Underline : TextDecorationType.None, color: appearance.tokens().link })
          .fontFamily(run.code ? 'monospace' : undefined)
          .onClick((): void => {
            this.open(run);
          })
      }, (run: TextRun, index: number): string => `${index}:${run.text}:${run.href}`)
    }
    .onClick((): void => {
      // The Text itself swallows taps that reach no span.
    })
  }

  /** Opens the address a link run names, outside the app, as the mobile bubble does. */
  private open(run: TextRun): void {
    if (run.href !== '') {
      void app.openExternal(run.href);
    }
  }
}

/**
 * A fenced or indented code block: monospace, the full width to scroll in, and a copy button
 * that turns to "Copied" for a moment once the code is on the clipboard. Mobile overlays an icon
 * button on the block's corner; a labelled button above the code covers none of it.
 */
@ComponentV2
struct CodeBlock {
  /** The code as the block shows it, tabs expanded. */
  @Param code: string = '';
  /** The code as its author wrote it, tabs kept: what the copy button puts on the clipboard. */
  @Param copyCode: string = '';
  @Local copied: boolean = false;
  private restoreTimer: number = -1;
  /** False once the block is gone: the clipboard may still answer a copy started before. */
  private mounted: boolean = true;

  aboutToDisappear(): void {
    this.mounted = false;
    if (this.restoreTimer >= 0) {
      clearTimeout(this.restoreTimer);
    }
  }

  private copy(): void {
    void putClipboard(this.copyCode).then((copied: boolean): void => {
      if (!copied || !this.mounted) {
        return;
      }
      this.copied = true;
      if (this.restoreTimer >= 0) {
        clearTimeout(this.restoreTimer);
      }
      this.restoreTimer = setTimeout((): void => {
        this.copied = false;
      }, 2000);
    });
  }

  build() {
    Column({ space: 4 }) {
      Row() {
        Blank()
        Button(this.copied ? t('Copied') : t('Copy code'))
          .height(28)
          .fontSize(typeScale.caption.fontSize)
          .backgroundColor(appearance.tokens().card)
          .fontColor(appearance.tokens().foreground)
          .onClick((): void => {
            this.copy();
          })
      }
      .width('100%')
      Scroll() {
        Text(this.code)
          .fontFamily('monospace')
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().foreground)
      }
      .scrollable(ScrollDirection.Horizontal)
      .width('100%')
      .align(Alignment.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .backgroundColor(appearance.tokens().secondary)
    .borderRadius(10)
  }
}

/** One markdown block node: the mobile renderer's subset, degraded where ArkTS cannot draw it. */
@ComponentV2
struct MarkdownNode {
  @Param node: MdNode | null = null;
  @Param color: string = '';
  @Param depth: number = 0;

  @Builder
  nodeBody(node: MdNode, marker: string, ordered: boolean) {
    if (node.type === 'doc') {
      // The document and other containers hand each child its own node.
      ForEach(node.children, (child: MdNode, index: number): void => {
        MarkdownNode({ node: child, color: this.color, depth: this.depth + 1 })
      }, (child: MdNode, index: number): string => `${index}:${child.type}:${child.text.slice(0, 40)}`)
    } else if (node.type === 'p') {
      InlineRuns({ node: node, color: this.color, fontSize: typeScale.body.fontSize })
    } else if (node.type === 'h') {
      // A heading is larger than the body text and opens a gap above itself, so the levels read
      // apart from each other and from the paragraph under them.
      InlineRuns({
        node: node,
        color: this.color,
        fontSize: Math.round(typeScale.body.fontSize * headingScale(node.level)),
        weight: FontWeight.Bold,
      })
        .margin({ top: 8 })
    } else if (node.type === 'codeblock') {
      // A fence with nothing in it (a stray closing fence) draws nothing, as mobile's code list
      // leaves it out.
      if (node.text.trim() !== '') {
        CodeBlock({ code: node.text, copyCode: node.copyText })
      }
    } else if (node.type === 'blockquote' || node.type === 'quote' || node.type === 'admonition') {
      // The bar is the quote's own left border, so it is as tall as the quote whatever that is
      // (a separate bar would need a share of a height the quote itself defines).
      Column({ space: 4 }) {
        ForEach(node.children, (child: MdNode): void => {
          MarkdownNode({ node: child, color: appearance.tokens().mutedForeground, depth: this.depth + 1 })
        }, (child: MdNode, index: number): string => `${index}:${child.type}:${child.text}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 8 })
      .border({ width: { left: 3 }, color: { left: appearance.tokens().faintForeground } })
    } else if (node.type === 'ul' || node.type === 'ol') {
      Column({ space: 2 }) {
        ForEach(node.children, (item: MdNode, index: number): void => {
          Row({ space: 6 }) {
            if (item.task !== '') {
              // A task item shows whether it is done where a bullet would be. It reports the bot's
              // list and does not edit it: the box itself ignores touches, a long-press still
              // reaches the bubble.
              Checkbox()
                .select(item.task === 'x')
                .width(18)
                .height(18)
                .margin({ top: 2 })
                .selectedColor(appearance.tokens().foreground)
                .unselectedColor(appearance.tokens().mutedForeground)
                .mark({ strokeColor: appearance.tokens().primaryForeground })
                .hitTestBehavior(HitTestMode.None)
            } else {
              Text(ordered ? `${index + node.start}.` : marker)
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
            }
            Column({ space: 2 }) {
              ForEach(item.children, (child: MdNode): void => {
                MarkdownNode({ node: child, color: this.color, depth: this.depth + 1 })
              }, (child: MdNode, childIndex: number): string => `${childIndex}:${child.type}:${child.text}`)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (item: MdNode, index: number): string => `${index}:${item.type}:${item.task}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (node.type === 'li') {
      // Reached only outside a list (the parser wraps items): read as its children.
      Column({ space: 2 }) {
        ForEach(node.children, (child: MdNode): void => {
          MarkdownNode({ node: child, color: this.color, depth: this.depth + 1 })
        }, (child: MdNode, index: number): string => `${index}:${child.type}`)
      }
      .alignItems(HorizontalAlign.Start)
    } else if (node.type === 'table') {
      // Cells wrap instead of scrolling, so the table stays inside the bubble at any font size.
      Column() {
        ForEach(node.children, (section: MdNode): void => {
          ForEach(section.children, (row: MdNode, rowIndex: number): void => {
            Row() {
              ForEach(row.children, (cell: MdNode, cellIndex: number): void => {
                InlineRuns({
                  node: cell,
                  color: this.color,
                  fontSize: typeScale.secondary.fontSize,
                  weight: cell.type === 'th' ? FontWeight.Bold : FontWeight.Normal,
                })
                  .layoutWeight(1)
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                  .border({
                    width: { right: cellIndex < row.children.length - 1 ? 1 : 0 },
                    color: { right: appearance.tokens().border },
                  })
              }, (cell: MdNode, cellIndex: number): string => `${cellIndex}:${cell.text}`)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .backgroundColor(section.type === 'thead' ? appearance.tokens().secondary : Color.Transparent)
            .border({
              width: { top: rowIndex > 0 || section.type !== 'thead' ? 1 : 0 },
              color: { top: appearance.tokens().border },
            })
          }, (row: MdNode, rowIndex: number): string => `${rowIndex}`)
        }, (section: MdNode, sectionIndex: number): string => `${sectionIndex}:${section.type}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .borderRadius(8)
      .clip(true)
      .border({ width: 1, color: appearance.tokens().border })
    } else if (node.type === 'hr') {
      // The border token is too faint to read on the bubble's own fill.
      Divider()
        .color(appearance.tokens().faintForeground)
        .width('100%')
    } else if (node.type === 'video') {
      // No video surface yet: the address it names reads as a link and opens outside.
      Text(node.href)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().link)
        .onClick((): void => {
          const href = openableHref(node.href);
          if (href !== '') {
            void app.openExternal(href);
          }
        })
    } else {
      InlineRuns({ node: node, color: this.color, fontSize: typeScale.body.fontSize })
    }
  }

  build() {
    if (this.node !== null) {
      // No width of its own: the column takes the width of its text, up to the bubble's maximum,
      // so a short reply sits in a bubble that hugs it.
      Column({ space: 6 }) {
        this.nodeBody(this.node!, this.node!.type === 'ul' ? '•' : '', this.node!.type === 'ol')
      }
      .alignItems(HorizontalAlign.Start)
    }
  }
}

/** A bot text block: its markdown tree. (Exported for the market listing's sample, M14.) */
@ComponentV2
export struct MarkdownText {
  @Param text: string = '';
  @Param color: string = '';
  @Local tree: MdNode | null = null;

  aboutToAppear(): void {
    this.rebuild(this.text);
  }

  @Monitor('text')
  onTextChange(): void {
    this.rebuild(this.text);
  }

  private rebuild(text: string): void {
    this.tree = parseMarkdown(text);
  }

  build() {
    Column({ space: 6 }) {
      MarkdownNode({ node: this.tree, color: this.color })
    }
    .alignItems(HorizontalAlign.Start)
  }
}

/* ------------------------------- user bubble: mentions and links ------------------------------- */

/**
 * The user's plain text as the mobile bubble draws it: a link keeps the bubble's text colour and
 * is underlined (link blue is too faint on the user bubble), a mentioned name is medium weight.
 * Mobile draws a small bot avatar before a mentioned name; with no inline avatar here the name
 * keeps its `@`.
 */
@ComponentV2
export struct UserText {
  @Param text: string = '';
  @Param targets: UserMentionTarget[] = [];
  @Param fontSize: number = 15;
  @Param color: string = '';
  @Local runs: UserTextRun[] = [];

  aboutToAppear(): void {
    this.rebuild(this.text, this.targets);
  }

  @Monitor('text', 'targets')
  onInputsChange(): void {
    this.rebuild(this.text, this.targets);
  }

  private rebuild(text: string, targets: UserMentionTarget[]): void {
    this.runs = userTextRuns(text, targets);
  }

  build() {
    Text() {
      ForEach(this.runs, (run: UserTextRun): void => {
        Span(run.text)
          .fontColor(this.color)
          .fontSize(this.fontSize)
          .fontWeight(run.target !== null ? FontWeight.Medium : FontWeight.Normal)
          .decoration(run.href === ''
            ? { type: TextDecorationType.None }
            : { type: TextDecorationType.Underline, color: this.color })
          .onClick((): void => {
            if (run.href !== '') {
              void app.openExternal(run.href);
            }
          })
      }, (run: UserTextRun, index: number): string => `${index}:${run.text}:${run.href}`)
    }
    .onClick((): void => {
      // The Text itself swallows taps that reach no span.
    })
  }
}

