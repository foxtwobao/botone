// Reusable configuration disclosure and real connection catalog state for templates and market.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { MarkdownText } from '../../chat/bubble-markdown';
import { ConnectorIcon } from '../../integrations/catalog/integration-controls';
import type { ConnectionCatalogItemView } from '../../../contract/decode-integrations';
import { t } from '../../../i18n/i18n';
import { templateApps } from './bot-template-rules';
import type { TemplateAppView } from './bot-template-rules';

export interface TemplateAddedRowView {
  key: string;
  title: string;
  detail: string;
  body: string;
  kind: string;
}

@ComponentV2
export struct TemplateAddsSection {
  @Param sectionLabel: string = '';
  @Param rows: TemplateAddedRowView[] = [];
  @Param appSlugs: string[] = [];
  @Param includeUnknownApps: boolean = false;
  @Param catalog: ConnectionCatalogItemView[] = [];
  @Local expanded: string = '';

  private apps(): TemplateAppView[] {
    return templateApps(this.appSlugs, this.catalog, this.includeUnknownApps);
  }

  @Builder
  rowIcon(kind: string) {
    Row() {
      if (kind === 'instructions') {
        SymbolGlyph($r('sys.symbol.text_alignleft'))
          .fontSize('17vp')
          .fontColor([appearance.tokens().foreground])
      } else if (kind === 'routine') {
        SymbolGlyph($r('sys.symbol.clock'))
          .fontSize('17vp')
          .fontColor([appearance.tokens().foreground])
      } else {
        SymbolGlyph($r('sys.symbol.doc_text'))
          .fontSize('17vp')
          .fontColor([appearance.tokens().foreground])
      }
    }
    .width(32)
    .height(32)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(appearance.tokens().secondary)
    .borderRadius(9)
    .accessibilityLevel('no')
  }

  @Builder
  addedRow(row: TemplateAddedRowView) {
    Column() {
      Row({ space: 10 }) {
        this.rowIcon(row.kind)
        Column({ space: 2 }) {
          Text(row.title)
            .fontSize(typeScale.body.fontSize)
            .fontWeight(FontWeight.Medium)
            .fontColor(appearance.tokens().foreground)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(row.detail)
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().mutedForeground)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        SymbolGlyph($r(this.expanded === row.key ? 'sys.symbol.chevron_down' : 'sys.symbol.chevron_right'))
          .fontSize('16vp')
          .fontColor([appearance.tokens().mutedForeground])
      }
      .width('100%')
      .padding({ left: 14, right: 12, top: 11, bottom: 11 })
      .accessibilityText(`${row.title}, ${row.detail}`)
      .accessibilityLevel('yes')
      .onClick((): void => {
        this.expanded = this.expanded === row.key ? '' : row.key;
      })
      if (this.expanded === row.key) {
        Column() {
          MarkdownText({ text: row.body, color: appearance.tokens().foreground })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 10, bottom: 14 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 8 }) {
      if (this.rows.length > 0) {
        Text(this.sectionLabel)
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
          .padding({ left: 4 })
        Column() {
          ForEach(this.rows, (row: TemplateAddedRowView): void => {
            this.addedRow(row)
          }, (row: TemplateAddedRowView): string => row.key)
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
        .backgroundColor(appearance.tokens().card)
      }
      if (this.apps().length > 0) {
        Text(t('Works with'))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().mutedForeground)
          .width('100%')
          .padding({ left: 4, top: 8 })
        Column() {
          ForEach(this.apps(), (app: TemplateAppView): void => {
            Row({ space: 12 }) {
              ConnectorIcon({ logo: app.logo, name: app.name, dimension: 32 })
              Text(app.name)
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (app.connected) {
                Row() {
                  SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
                    .fontSize('18vp')
                    .fontColor([appearance.tokens().success])
                }
                .id('template-connected-check')
                .accessibilityText(t('Connected'))
              }
            }
            .width('100%')
            .constraintSize({ minHeight: 54 })
            .padding({ left: 14, right: 14, top: 9, bottom: 9 })
          }, (app: TemplateAppView): string => app.slug)
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
        .backgroundColor(appearance.tokens().card)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct BotTemplateIcon {
  @Param templateId: string = '';
  @Param dimension: number = 36;

  build() {
    Row() {
      if (this.templateId === 'morning-briefing') {
        SymbolGlyph($r('sys.symbol.sun_max'))
          .fontSize(`${Math.round(this.dimension * 0.48)}vp`)
          .fontColor([appearance.tokens().foreground])
      } else if (this.templateId === 'inbox-triage') {
        SymbolGlyph($r('sys.symbol.inbox'))
          .fontSize(`${Math.round(this.dimension * 0.48)}vp`)
          .fontColor([appearance.tokens().foreground])
      } else if (this.templateId === 'pr-reviewer') {
        SymbolGlyph($r('sys.symbol.arrow_triangle_merge'))
          .fontSize(`${Math.round(this.dimension * 0.48)}vp`)
          .fontColor([appearance.tokens().foreground])
      } else if (this.templateId === 'topic-watch') {
        SymbolGlyph($r('sys.symbol.telescope'))
          .fontSize(`${Math.round(this.dimension * 0.48)}vp`)
          .fontColor([appearance.tokens().foreground])
      } else {
        SymbolGlyph($r('sys.symbol.square_grid_2x2'))
          .fontSize(`${Math.round(this.dimension * 0.48)}vp`)
          .fontColor([appearance.tokens().foreground])
      }
    }
    .width(this.dimension)
    .height(this.dimension)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(appearance.tokens().secondary)
    .borderRadius(Math.round(this.dimension * 0.3))
    .accessibilityLevel('no')
  }
}
