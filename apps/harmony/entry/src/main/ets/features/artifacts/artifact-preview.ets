import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import type { ArtifactView } from '../../contract/decode-artifacts';
import { artifactPreviewKind, ATTACHMENT_MAX_BYTES } from '../../thread/attachments';
import { artifactTextPreview, TEXT_PREVIEW_MAX_BYTES } from './artifact-rules';

export interface ArtifactPreviewContent {
  kind: string;
  path: string;
  text: string;
}

function readText(path: string, length: number): string {
  if (length <= 0) return '';
  let file: fs.File | null = null;
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buffer = new ArrayBuffer(length);
    const read = fs.readSync(file.fd, buffer, { offset: 0, length: length });
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, read));
  } catch (err) {
    throw new Error('Unexpected response from the server');
  } finally {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (err) {
        // The preview is already read; a failed close does not change its contents.
      }
    }
  }
}

function readStart(path: string, size: number): string {
  return readText(path, Math.max(0, Math.min(size, TEXT_PREVIEW_MAX_BYTES)));
}

/** Whole HTML or nothing; Markdown and text never lay out more than the first 100k characters. */
export function computeArtifactPreview(artifact: ArtifactView, path: string): ArtifactPreviewContent {
  const kind = artifactPreviewKind(artifact.mimeType);
  if (kind === 'html') {
    return { kind: artifact.size > ATTACHMENT_MAX_BYTES ? 'too-large' : 'html',
      path: path, text: artifact.size > ATTACHMENT_MAX_BYTES ? '' : readText(path, artifact.size) };
  }
  if (kind === 'markdown' || kind === 'text') {
    return { kind: kind, path: path, text: artifactTextPreview(readStart(path, artifact.size)) };
  }
  if (kind === 'pdf' || kind === 'image' || kind === 'video') {
    return { kind: kind, path: path, text: '' };
  }
  return { kind: 'unsupported', path: path, text: '' };
}
