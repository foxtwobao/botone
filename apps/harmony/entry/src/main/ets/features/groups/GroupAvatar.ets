// Group avatar layout shared by creation preview and group surfaces: diagonal, triangle, then +N.
import { appearance } from '../../uikit/theme';
import { ChatAvatar } from '../../uikit/avatar';
import { typeScale } from '../../uikit/tokens.generated';
import type { GroupMemberView } from '../../contract/decode';

@ComponentV2
export struct GroupAvatar {
  @Param members: GroupMemberView[] = [];
  @Param diameter: number = 54;

  private memberScale(): number {
    return this.members.length === 2 ? 0.65 : this.members.length >= 3 ? 0.54 : 1;
  }

  private mini(): number {
    return Math.round(this.diameter * this.memberScale());
  }

  private center(): number {
    return (this.diameter - this.mini()) / 2;
  }

  private end(): number {
    return this.diameter - this.mini();
  }

  build() {
    Stack() {
      if (this.members.length === 0) {
        Stack({ alignContent: Alignment.Center }) {
          Circle().width(this.diameter).height(this.diameter).fill(appearance.tokens().muted)
          Text('＋').fontSize(this.diameter * 0.4).fontColor(appearance.tokens().mutedForeground)
        }
      } else if (this.members.length === 1) {
        ChatAvatar({
          kind: 'bot', name: this.members[0].name, color: this.members[0].color, diameter: this.diameter,
        })
      } else {
        ChatAvatar({ kind: 'bot', name: this.members[0].name, color: this.members[0].color, diameter: this.mini() })
          .position({ x: this.members.length >= 3 ? this.center() : 0, y: 0 })
        ChatAvatar({ kind: 'bot', name: this.members[1].name, color: this.members[1].color, diameter: this.mini() })
          .position({ x: this.members.length === 2 ? this.end() : 0, y: this.end() })
        if (this.members.length === 3) {
          ChatAvatar({ kind: 'bot', name: this.members[2].name, color: this.members[2].color, diameter: this.mini() })
            .position({ x: this.end(), y: this.end() })
        } else if (this.members.length > 3) {
          Stack({ alignContent: Alignment.Center }) {
            Circle().width(this.mini()).height(this.mini()).fill(appearance.tokens().muted)
            Text(`+${this.members.length - 2}`)
              .fontSize(typeScale.caption.fontSize)
              .fontWeight(FontWeight.Medium)
              .fontColor(appearance.tokens().foreground)
          }
          .position({ x: this.end(), y: this.end() })
        }
      }
    }
    .width(this.diameter)
    .height(this.diameter)
  }
}
