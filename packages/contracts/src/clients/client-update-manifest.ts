import { z } from "zod";

const installer = z.object({
  url: z.url({ protocol: /^https$/ }),
  size: z.number().int().positive().max(1_000_000_000),
});

const androidUpdate = installer.extend({
  versionCode: z.number().int().positive().max(2_100_000_000),
  sha256: z.string().regex(/^[0-9a-f]{64}$/),
});

const desktopUpdate = installer.extend({
  version: z.string().regex(/^(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})$/),
  sha512: z.string().regex(/^[A-Za-z0-9+/]{86}==$/),
});

export const clientUpdateManifest = z.object({
  android: androidUpdate.optional(),
  macos: desktopUpdate.optional(),
  windows: desktopUpdate
    .extend({
      botoneSignature: z.string().regex(/^[A-Za-z0-9+/]{86}==$/),
    })
    .optional(),
});

export type AndroidClientUpdate = z.infer<typeof androidUpdate>;

export async function fetchClientUpdateManifest(
  fetchManifest: (url: string) => Promise<Response>,
  url: string,
  fallbackUrl?: string,
): Promise<unknown> {
  const read = async (source: string, allowMissing: boolean): Promise<unknown> => {
    const response = await fetchManifest(source);
    if (allowMissing && response.status === 404) return {};
    if (!response.ok) {
      throw Object.assign(new Error(`Update check failed (HTTP ${response.status}).`), {
        statusCode: response.status,
      });
    }
    return response.json();
  };

  try {
    return await read(url, !fallbackUrl);
  } catch (error) {
    if (!fallbackUrl) throw error;
    return read(fallbackUrl, true);
  }
}
