import { AttachmentViewer } from './attachment-viewer';
import type { AttachmentViewerItem } from './attachment-viewer';
import { parseArtifactGallery } from '../artifacts/artifact-rules';
import { artifactPreviewKind } from '../../thread/attachments';

/** Standalone /image destination; chat uses the same viewer in a content cover. */
@ComponentV2
export struct ImageViewerPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param artifactId: string = '';
  @Param name: string = '';
  @Param mimeType: string = 'image/png';
  @Param botId: string = '';
  @Param groupId: string = '';
  @Param messageId: string = '';
  @Param threadId: string = '';
  @Param gallery: string = '';

  private item(): AttachmentViewerItem {
    return {
      reference: { botId: this.botId, groupId: this.groupId, artifactId: this.artifactId, mimeType: this.mimeType },
      name: this.name,
    };
  }

  private pictures(): AttachmentViewerItem[] {
    const items = parseArtifactGallery(this.gallery).filter((target): boolean =>
      artifactPreviewKind(target.mimeType) === 'image').map((target): AttachmentViewerItem => ({
      reference: { botId: this.botId, groupId: this.groupId, artifactId: target.id, mimeType: target.mimeType },
      name: target.name,
    }));
    return items.length > 1 && items.some((entry: AttachmentViewerItem): boolean =>
      entry.reference.artifactId === this.artifactId) ? items : [];
  }

  build() {
    NavDestination() {
      AttachmentViewer({ item: this.item(), gallery: this.pictures(), messageId: this.messageId,
        threadId: this.threadId, onClose: (): void => { if (this.stack.size() > 0) this.stack.pop(); } })
    }
    .hideTitleBar(true)
    .backgroundColor(Color.Black)
  }
}
