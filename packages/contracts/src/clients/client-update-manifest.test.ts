import { expect, it, vi } from "vitest";
import { fetchClientUpdateManifest } from "./client-update-manifest.js";

it("reads the fallback manifest when the first endpoint refuses the request", async () => {
  const url = "https://downloads.example.com/latest.json";
  const fallbackUrl = "https://api.example.com/latest.json";
  const manifest = { macos: { version: "1.2.3" } };
  const fetchManifest = vi
    .fn<(url: string) => Promise<Response>>()
    .mockResolvedValueOnce(new Response(null, { status: 403 }))
    .mockResolvedValueOnce(Response.json(manifest));

  await expect(fetchClientUpdateManifest(fetchManifest, url, fallbackUrl)).resolves.toEqual(
    manifest,
  );
  expect(fetchManifest.mock.calls).toEqual([[url], [fallbackUrl]]);
});
