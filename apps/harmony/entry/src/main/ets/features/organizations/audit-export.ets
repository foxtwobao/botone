// GET /api/audit-events/export streams the whole filtered log, including a valid empty result.
// Keep the bytes out of the RPC cache and check the selection again before handing over a file.
import type { common } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import type { systemShare } from '@kit.ShareKit';
import { t } from '../../i18n/i18n';
import { RpcError } from '../../net/errors';
import { responseHeaders, RPC_TIMEOUT_MS } from '../../net/http';
import type { RequestCancellation } from '../../net/request-cancellation';
import { captureContext } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { contextIsCurrent } from '../../query/query-cache';
import { auditExportPath } from './organization-rules';
import type { AuditFilterView } from './organization-rules';
import { showOrganizationShare } from './organization-share';

const EXPORT_IDLE_MS = 60_000;

async function downloadLog(pinned: RpcContext, path: string, fd: number, cancel: RequestCancellation): Promise<void> {
  const request = http.createHttp();
  const failure = new RpcError(t('Could not export the log.'));
  let timer = -1;
  let finished = false;
  let totalBytes = 0;
  let contentLength: number | null = null;
  try {
    await new Promise<void>((resolve: () => void, reject: (error: RpcError) => void): void => {
      let ended = false;
      let accepted = false;
      const fail = (): void => {
        finished = true;
        reject(failure);
      };
      // NetworkKit may deliver the last byte before the status promise settles.
      const finish = (): void => {
        if (finished || !ended || !accepted) return;
        if (contentLength !== null && totalBytes !== contentLength) {
          fail();
          return;
        }
        finished = true;
        resolve();
      };
      cancel.listen(fail);
      const armIdle = (): void => {
        if (timer !== -1) clearTimeout(timer);
        timer = setTimeout(fail, EXPORT_IDLE_MS);
      };
      armIdle();
      request.on('headersReceive', (raw: Object): void => {
        if (finished) return;
        armIdle();
        const headers = responseHeaders(raw);
        const declared = headers['content-length'];
        contentLength = declared !== undefined && headers['content-encoding'] === undefined ? Number(declared) : null;
      });
      request.on('dataReceive', (chunk: ArrayBuffer): void => {
        if (finished) return;
        armIdle();
        try {
          if (!contextIsCurrent(pinned) || fileIo.writeSync(fd, chunk) !== chunk.byteLength) fail();
          totalBytes += chunk.byteLength;
        } catch (err) {
          fail();
        }
      });
      request.on('dataEnd', (): void => {
        ended = true;
        finish();
      });
      try {
        const header: Record<string, string> = {};
        header['origin'] = 'rakazo://';
        for (const key of Object.keys(pinned.headers)) {
          header[key] = pinned.headers[key];
        }
        request.requestInStream(`${pinned.apiBase}${path}`, {
          method: http.RequestMethod.GET,
          header: header,
          usingCache: false,
          maxRedirects: 0,
          connectTimeout: RPC_TIMEOUT_MS,
          // A nonzero native readTimeout caps the whole download, not the gap between chunks.
          readTimeout: 0,
        }).then((status: number): void => {
          if (status !== 200) {
            fail();
            return;
          }
          accepted = true;
          finish();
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
