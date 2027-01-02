// B10: the invite page the chat's gift opens (mobile invite.tsx): what the friend and the owner
// each get, what was earned, and the link. Without a link for this Space there is nothing to
// show, so the page closes at once.
import type { common } from '@kit.AbilityKit';
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { ActionButton } from '../../../uikit/controls';
import { ModelPageHeader } from '../../models/ui/model-controls';
import { t } from '../../../i18n/i18n';
import { referral } from '../usage/referral';
import { INVITED_TRIAL_WEEKS } from '../usage/usage-rules';
import { shareLink } from './share-link';

@ComponentV2
export struct InvitePage {
  @Param stack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    if (referral.current() === null) {
      this.stack.pop();
    }
  }

  private rewards(): string {
    const earned: number | undefined = referral.current()?.rewards;
    if (earned === undefined || earned === 0) {
      return '';
    }
    return earned === 1 ? t('1 free month earned')
      : t('{count} free months earned', { 'count': earned });
  }

  private async share(): Promise<void> {
    const url: string | undefined = referral.current()?.url;
    if (url) {
      await shareLink(this.getUIContext().getHostContext() as common.UIAbilityContext, url, t('Share link'));
    }
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({
          title: t('Invite friends'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 20 }) {
            Text(t('Give a friend {weeks} weeks free', { 'weeks': INVITED_TRIAL_WEEKS }))
              .fontSize(typeScale.title.fontSize)
              .fontWeight(FontWeight.Bold)
              .fontColor(appearance.tokens().foreground)
              .textAlign(TextAlign.Center)
              .width('100%')
            Column({ space: 12 }) {
              Text(t('They get {weeks} weeks free.', { 'weeks': INVITED_TRIAL_WEEKS }))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .width('100%')
              Text(t('You get a free month when they start their trial with a new card.'))
                .fontSize(typeScale.body.fontSize)
                .fontColor(appearance.tokens().foreground)
                .width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor(appearance.tokens().card)
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            if (this.rewards()) {
              Text(this.rewards())
                .fontSize(typeScale.secondary.fontSize)
                .fontColor(appearance.tokens().mutedForeground)
                .textAlign(TextAlign.Center)
                .width('100%')
            }
            ActionButton({
              label: t('Share link'), kind: 'primary',
              onTap: (): void => { void this.share(); },
            })
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 16, bottom: 24 })
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
