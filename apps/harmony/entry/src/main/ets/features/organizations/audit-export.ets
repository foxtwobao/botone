// GET /api/audit-events/export streams the whole filtered log, including a valid empty result.
// Keep the bytes out of the RPC cache and check the selection again before handing over a file.
import type { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import type { systemShare } from '@kit.ShareKit';
import { t } from '../../i18n/i18n';
import { RpcError } from '../../net/errors';
import { RPC_TIMEOUT_MS } from '../../net/http';
import type { RequestCancellation } from '../../net/request-cancellation';
import { captureContext } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { contextIsCurrent } from '../../query/query-cache';
import { auditExportPath } from './organization-rules';
import type { AuditFilterView } from './organization-rules';
import { showOrganizationShare } from './organization-share';

const EXPORT_TIMEOUT_MS = 60_000;

async function downloadLog(pinned: RpcContext, path: string, fd: number, cancel: RequestCancellation): Promise<void> {
  const request = http.createHttp();
  const failure = new RpcError(t('Could not export the log.'));
  let timer = -1;
  let finished = false;
  try {
    await new Promise<void>((resolve: () => void, reject: (error: RpcError) => void): void => {
      let ended = false;
      let accepted = false;
      const fail = (): void => {
        finished = true;
        reject(failure);
      };
      cancel.listen(fail);
      timer = setTimeout(fail, EXPORT_TIMEOUT_MS);
      request.on('dataReceive', (chunk: ArrayBuffer): void => {
        if (finished) return;
        try {
          if (!contextIsCurrent(pinned) || fileIo.writeSync(fd, chunk) !== chunk.byteLength) fail();
        } catch (err) {
          fail();
        }
      });
      // NetworkKit can deliver the final byte before settling the HTTP status promise.
      request.on('dataEnd', (): void => {
        ended = true;
        if (accepted) resolve();
      });
      try {
        request.requestInStream(`${pinned.apiBase}${path}`, {
          method: http.RequestMethod.GET,
          header: pinned.headers,
          usingCache: false,
          maxRedirects: 0,
          connectTimeout: RPC_TIMEOUT_MS,
          readTimeout: EXPORT_TIMEOUT_MS,
        }).then((status: number): void => {
          if (status !== 200) {
            fail();
            return;
          }
          accepted = true;
          if (ended) resolve();
        }, fail);
      } catch (err) {
        fail();
      }
    });
  } finally {
    finished = true;
    cancel.listen(null);
    if (timer !== -1) clearTimeout(timer);
    request.destroy();
  }
}

export async function shareAuditExport(context: common.UIAbilityContext,
  filter: AuditFilterView, cancel: RequestCancellation): Promise<void> {
  const pinned = await captureContext();
  cancel.check();
  if (!contextIsCurrent(pinned)) return;
  const path = `${context.cacheDir}/audit-${Date.now()}.jsonl`;
  const discard = (): void => {
    try {
      fileIo.unlinkSync(path);
    } catch (err) {
      // The cache file may already have been reclaimed.
    }
  };
  try {
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
    try {
      await downloadLog(pinned, auditExportPath(filter), file.fd, cancel);
    } finally {
      fileIo.closeSync(file);
    }
    cancel.check();
    if (!contextIsCurrent(pinned)) {
      discard();
      return;
    }
    const record: systemShare.SharedRecord = {
      utd: uniformTypeDescriptor.UniformDataType.FILE as string,
      uri: fileUri.getUriFromPath(path), title: 'audit-log.jsonl',
    };
    await showOrganizationShare(context, record, discard);
  } catch (err) {
    discard();
    throw new RpcError(t('Could not export the log.'));
  }
}
