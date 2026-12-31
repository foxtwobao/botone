import { rpc, type RpcContext } from '../../net/rpc';

/** Each picture a page names, as the data URL the server returns; one that cannot be read is left out. */
export async function readPageImages(context: RpcContext, pageId: string, version: number,
  images: Record<string, string>): Promise<Record<string, string>> {
  const sources: Record<string, string> = {};
  await Promise.all(Object.keys(images).map(async (name: string): Promise<void> => {
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = pageId;
      input['version'] = version;
      input['imageId'] = images[name];
      const value = await rpc('pageReviews/image', input, { context: context });
      const src = (value as Record<string, Object>)['src'];
      if (typeof src === 'string' && (src as string).indexOf('data:image/') === 0) {
        sources[name] = src as string;
      }
    } catch (err) {
      // The page is shown without this picture.
    }
  }));
  return sources;
}
