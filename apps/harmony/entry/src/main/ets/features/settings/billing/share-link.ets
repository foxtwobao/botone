// B10: the system share sheet for a link (the page share's hyperlink record). A person who
// dismisses the sheet shares nothing; the caller does not treat that as a failure to show.
import type { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';

let active: systemShare.ShareController | null = null;

export async function shareLink(context: common.UIAbilityContext | null, link: string,
  title: string): Promise<void> {
  if (context === null) {
    return;
  }
  const record: systemShare.SharedRecord = {
    utd: uniformTypeDescriptor.UniformDataType.HYPERLINK, content: link, title: title,
  };
  const controller = new systemShare.ShareController(new systemShare.SharedData(record));
  active = controller;
  controller.on('dismiss', (): void => {
    if (active === controller) {
      active = null;
    }
  });
  try {
    await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
  } catch (err) {
    if (active === controller) {
      active = null;
    }
  }
}
