// The text surfaces of a message bubble (MessageBubble): a bot's markdown tree rendered as the
// mobile bubble renders it (headings, lists, quotes, fenced code with copy, links, tables), and a
// person's plain text with @Name mentions and links.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import type { TextStyle } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import { parseMarkdown } from '../../thread/markdown-lite';
import { inlineRuns } from './markdown-runs';
import type { TextRun } from './markdown-runs';
import type { MdNode } from '../../thread/markdown-types';
import { userTextRuns } from '../../thread/message-mentions';
import type { UserMentionTarget, UserTextRun } from '../../thread/message-mentions';
import { sanitizeMarkdownUrl } from '../../thread/message-links';
import { openExternalLink } from './external-link';
import { putClipboard } from './bubble-clipboard';
import { inlineWords, paragraphSegments } from './markdown-runs';
import type { ParagraphSegment } from './markdown-runs';
import { MarkdownImage } from './markdown-image';
import { codeLanguageLabel, codeTokenColor, highlightCode, isProseFence } from '../../thread/markdown-code-highlight';
import type { CodeToken } from '../../thread/markdown-code-highlight';
import { tableTextDirection } from '../../thread/text-direction';

/** Where a link opens, or empty when it opens nothing: only the schemes the app may follow. */
function openableHref(href: string): string {
  return sanitizeMarkdownUrl(href) ?? '';
}

/** The gap between two markdown blocks, as the mobile renderer sets it. */
const BLOCK_GAP = 8;
/** A heading opens a wider gap above itself than the gap under it, so it reads as a section. */
const HEADING_GAP = 4;
/** The column a list marker sits in, and the gap between the marker and the item's text. */
const MARKER_COLUMN = 18;
const MARKER_GAP = 8;

/** A heading's size and leading: the type scale's own steps, H1 to H4 (H5 and H6 read as H4). */
function headingStyle(level: number): TextStyle {
  return level <= 1 ? typeScale.title : level === 2 ? typeScale.headline : level === 3 ? typeScale.body : typeScale.secondary;
}

/* ------------------------------- markdown tree rendering ------------------------------- */

/** One node's inline children as a Text of styled Spans (flat runs: Span takes no children). */
@ComponentV2
struct InlineRuns {
  @Param node: MdNode | null = null;
  @Param color: string = '';
  /** The size and leading of the text: one step of the type scale. */
  @Param style: TextStyle = typeScale.body;
  /** The weight unmarked runs take (headings draw bold). */
  @Param weight: FontWeight = FontWeight.Normal;
  @Param selectable: boolean = false;

  build() {
    Text() {
      ForEach(this.node === null ? [] : inlineRuns(this.node), (run: TextRun): void => {
        Span(run.text)
          .fontColor(run.href !== '' ? appearance.tokens().link : this.color)
          .fontSize(run.code ? typeScale.caption.fontSize : this.style.fontSize)
          .fontWeight(run.bold ? FontWeight.Bold : this.weight)
          .fontStyle(run.italic ? FontStyle.Italic : FontStyle.Normal)
          .decoration(run.strike
            ? { type: TextDecorationType.LineThrough, color: this.color }
            : { type: run.href !== '' ? TextDecorationType.Underline : TextDecorationType.None, color: appearance.tokens().link })
          .fontFamily(run.code ? 'monospace' : undefined)
          // Chinese has no monospaced face, so code in it reads only by this tint.
          .textBackgroundStyle({ color: run.code ? appearance.tokens().input : Color.Transparent, radius: 4 })
          .onClick((): void => {
            this.open(run);
          })
      }, (run: TextRun, index: number): string => `${index}:${run.text}:${run.href}`)
    }
    .lineHeight(this.style.lineHeight)
    .copyOption(this.selectable ? CopyOptions.LocalDevice : CopyOptions.None)
    .onClick((): void => {
      // The Text itself swallows taps that reach no span.
    })
  }

  /** Opens the address a link run names, outside the app, asking first for a site not trusted. */
  private open(run: TextRun): void {
    if (run.href !== '') {
      openExternalLink(this.getUIContext(), run.href);
    }
  }
}

/** rtl when the table's header reads right to left: its first column then sits on the right. */
function tableDirection(node: MdNode): string {
  const headers: string[] = [];
  const rows: string[][] = [];
  for (const section of node.children) {
    for (const row of section.children) {
      const cells: string[] = row.children.map((cell: MdNode): string => inlineWords(cell));
      if (section.type === 'thead') {
        headers.push(...cells);
      } else {
        rows.push(cells);
      }
    }
  }
  return tableTextDirection(headers, rows);
}

/**
 * A fenced or indented code block: monospace, colored by what each piece is (B10), named by its
 * language, the full width to scroll in, and a copy button that turns to "Copied" for a moment
 * once the code is on the clipboard. Mobile overlays an icon button on the block's corner; a
 * labelled button above the code covers none of it. A plain-text fence wraps as prose.
 */
@ComponentV2
export struct CodeBlock {
  /** The code as the block shows it, tabs expanded. */
  @Param code: string = '';
  /** The code as its author wrote it, tabs kept: what the copy button puts on the clipboard. */
  @Param copyCode: string = '';
  /** The language the fence names; empty for a fence that names none. */
  @Param language: string = '';
  @Param selectable: boolean = false;
  @Local copied: boolean = false;
  private restoreTimer: number = -1;
  /** The code as colored pieces, read once: the block's text does not change under it. */
  private tokens: CodeToken[] = [];
  private prose: boolean = false;
  private label: string = '';
  /** False once the block is gone: the clipboard may still answer a copy started before. */
  private mounted: boolean = true;

  aboutToAppear(): void {
    this.prose = isProseFence(this.language, this.code);
    this.label = this.prose ? '' : codeLanguageLabel(this.language);
    this.tokens = highlightCode(this.code, this.language);
  }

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
      if (this.prose) {
        // A plain-text draft wraps like a paragraph; it is read, not copied as code.
        Text(this.code.trimEnd())
          .fontSize(typeScale.body.fontSize)
          .lineHeight(typeScale.body.lineHeight)
          .fontColor(appearance.tokens().foreground)
          .copyOption(this.selectable ? CopyOptions.LocalDevice : CopyOptions.None)
      } else {
      Row() {
        if (this.label) {
          Text(this.label)
            .fontSize(typeScale.caption.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
        }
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
        // The parser keeps the newline that closes the last line; drawn, it is a blank line that
        // leaves every block bottom-heavy.
        Text() {
          ForEach(this.tokens, (token: CodeToken): void => {
            Span(token.text)
              .fontColor(codeTokenColor(token.kind, appearance.dark) ?? appearance.tokens().foreground)
          }, (token: CodeToken, index: number): string => `${index}:${token.kind}:${token.text}`)
        }
          .fontFamily('monospace')
          .fontSize(typeScale.caption.fontSize)
          .fontColor(appearance.tokens().foreground)
          .copyOption(this.selectable ? CopyOptions.LocalDevice : CopyOptions.None)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .backgroundColor(appearance.tokens().secondary)
    .borderRadius(10)
    .borderWidth(1)
    .borderColor(appearance.tokens().border)
  }
}

/** One markdown block node: the mobile renderer's subset, degraded where ArkTS cannot draw it. */
@ComponentV2
struct MarkdownNode {
  @Param node: MdNode | null = null;
  @Param color: string = '';
  @Param depth: number = 0;
  /** True for a message's first block: it opens no gap above itself. */
  @Param lead: boolean = false;
  @Param selectable: boolean = false;

  @Builder
  nodeBody(node: MdNode, marker: string, ordered: boolean) {
    if (node.type === 'doc') {
      // The document and other containers hand each child its own node.
      ForEach(node.children, (child: MdNode, index: number): void => {
        MarkdownNode({ node: child, color: this.color, depth: this.depth + 1, lead: index === 0,
          selectable: this.selectable })
      }, (child: MdNode, index: number): string => `${index}:${child.type}:${child.text.slice(0, 40)}`)
    } else if (node.type === 'p') {
      // An image takes its own line: the text around it stays inline runs (B10).
      Column({ space: BLOCK_GAP }) {
        ForEach(paragraphSegments(node), (segment: ParagraphSegment): void => {
          if (segment.image !== null) {
            MarkdownImage({
              href: segment.image.href, alt: inlineWords(segment.image), title: segment.image.title,
              selectable: this.selectable,
            })
          } else if (segment.text !== null) {
            InlineRuns({ node: segment.text, color: this.color, style: typeScale.body, selectable: this.selectable })
          }
        }, (segment: ParagraphSegment): string => segment.key)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (node.type === 'h') {
      // A heading opens a wider gap above itself than the gap under it, so the levels read apart
      // from each other and from the paragraph under them.
      InlineRuns({
        node: node,
        color: this.color,
        style: headingStyle(node.level),
        weight: FontWeight.Bold,
        selectable: this.selectable,
      })
        .margin({ top: this.lead ? 0 : HEADING_GAP })
    } else if (node.type === 'codeblock') {
      // A fence with nothing in it (a stray closing fence) draws nothing, as mobile's code list
      // leaves it out.
      if (node.text.trim() !== '') {
        CodeBlock({
          code: node.text, copyCode: node.copyText, language: node.lang, selectable: this.selectable,
        })
      }
    } else if (node.type === 'blockquote' || node.type === 'quote' || node.type === 'admonition') {
      // The bar is the quote's own left border, so it is as tall as the quote whatever that is
      // (a separate bar would need a share of a height the quote itself defines).
      Column({ space: BLOCK_GAP }) {
        ForEach(node.children, (child: MdNode): void => {
          MarkdownNode({ node: child, color: appearance.tokens().mutedForeground, depth: this.depth + 1,
            selectable: this.selectable })
        }, (child: MdNode, index: number): string => `${index}:${child.type}:${child.text}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 8 })
      .border({ width: { left: 3 }, color: { left: appearance.tokens().faintForeground } })
    } else if (node.type === 'ul' || node.type === 'ol') {
      Column({ space: BLOCK_GAP }) {
        ForEach(node.children, (item: MdNode, index: number): void => {
          Row({ space: MARKER_GAP }) {
            if (item.task !== '') {
              // A task item shows whether it is done where a bullet would be. It reports the bot's
              // list and does not edit it: the box itself ignores touches, a long-press still
              // reaches the bubble. The box lays out wider than it draws (its own padding, which
              // a padding of 0 does not remove), so the marker column holds it to MARKER_COLUMN
              // and centres it there: the item's text then starts where a plain list's does.
              Row() {
                Checkbox()
                  .select(item.task === 'x')
                  .width(18)
                  .height(18)
                  .margin({ top: 2 })
                  .selectedColor(appearance.tokens().foreground)
                  .unselectedColor(appearance.tokens().mutedForeground)
                  .mark({ strokeColor: appearance.tokens().primaryForeground })
                  .hitTestBehavior(HitTestMode.None)
              }
              .width(MARKER_COLUMN)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Top)
            } else {
              Text(ordered ? `${index + node.start}.` : marker)
                .fontSize(typeScale.body.fontSize)
                .lineHeight(typeScale.body.lineHeight)
                .fontColor(appearance.tokens().mutedForeground)
                .constraintSize({ minWidth: MARKER_COLUMN })
                .textAlign(TextAlign.End)
            }
            Column({ space: BLOCK_GAP }) {
              ForEach(item.children, (child: MdNode): void => {
                MarkdownNode({ node: child, color: this.color, depth: this.depth + 1, selectable: this.selectable })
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
      Column({ space: BLOCK_GAP }) {
        ForEach(node.children, (child: MdNode): void => {
          MarkdownNode({ node: child, color: this.color, depth: this.depth + 1, selectable: this.selectable })
        }, (child: MdNode, index: number): string => `${index}:${child.type}`)
      }
      .alignItems(HorizontalAlign.Start)
    } else if (node.type === 'table') {
      // Cells keep a readable width and the table scrolls sideways (B10); a table whose header
      // reads right to left lists its first column on the right.
      Scroll() {
      Column() {
        ForEach(node.children, (section: MdNode): void => {
          ForEach(section.children, (row: MdNode, rowIndex: number): void => {
            Row() {
              ForEach(row.children, (cell: MdNode, cellIndex: number): void => {
                InlineRuns({
                  node: cell,
                  color: this.color,
                  style: typeScale.secondary,
                  weight: cell.type === 'th' ? FontWeight.Bold : FontWeight.Normal,
                  selectable: this.selectable,
                })
                  .constraintSize({ minWidth: 80, maxWidth: 260 })
                  .padding({ left: 6, right: 6, top: 8, bottom: 8 })
                  .border({
                    width: { right: cellIndex < row.children.length - 1 ? 1 : 0 },
                    color: { right: appearance.tokens().border },
                  })
              }, (cell: MdNode, cellIndex: number): string => `${cellIndex}:${cell.text}`)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .border({
              width: { top: rowIndex > 0 || section.type !== 'thead' ? 1 : 0 },
              color: { top: appearance.tokens().border },
            })
          }, (row: MdNode, rowIndex: number): string => `${rowIndex}`)
        }, (section: MdNode, sectionIndex: number): string => `${sectionIndex}:${section.type}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .border({ width: 1, color: appearance.tokens().border })
      .direction(tableDirection(node) === 'rtl' ? Direction.Rtl : Direction.Ltr)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
    } else if (node.type === 'hr') {
      Divider()
        .color(appearance.tokens().border)
        .width('100%')
    } else if (node.type === 'video') {
      // No video surface yet: the address it names reads as a link and opens outside.
      Text(node.href)
        .fontSize(typeScale.body.fontSize)
        .fontColor(appearance.tokens().link)
        .onClick((): void => {
          const href = openableHref(node.href);
          if (href !== '') {
            openExternalLink(this.getUIContext(), href);
          }
        })
    } else {
      InlineRuns({ node: node, color: this.color, style: typeScale.body, selectable: this.selectable })
    }
  }

  build() {
    if (this.node !== null) {
      // No width of its own: the column takes the width of its text, up to the bubble's maximum,
      // so a short reply sits in a bubble that hugs it.
      Column({ space: BLOCK_GAP }) {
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
  @Param selectable: boolean = false;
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
    Column({ space: BLOCK_GAP }) {
      MarkdownNode({ node: this.tree, color: this.color, selectable: this.selectable })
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
              openExternalLink(this.getUIContext(), run.href);
            }
          })
      }, (run: UserTextRun, index: number): string => `${index}:${run.text}:${run.href}`)
    }
    .lineHeight(typeScale.body.lineHeight)
    .onClick((): void => {
      // The Text itself swallows taps that reach no span.
    })
  }
}

