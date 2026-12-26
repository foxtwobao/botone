// The bubble's copy actions: a message's text or a code block's code onto the clipboard.
import { pasteboard } from '@kit.BasicServicesKit';

/** Puts text on the clipboard and says whether it did: a system that refuses has nothing to show
 *  for it, and its rejection must not surface as an unhandled one. */
export async function putClipboard(text: string): Promise<boolean> {
  try {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await pasteboard.getSystemPasteboard().setData(data);
    return true;
  } catch (err) {
    // The message stays on screen to copy again.
    return false;
  }
}

