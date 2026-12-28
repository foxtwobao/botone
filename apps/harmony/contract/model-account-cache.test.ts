import { deferred } from "@rakazo/core/test-async";
import { describe, expect, it } from "vitest";
import type { ModelAccountConfigView } from "../entry/src/main/ets/features/models/account/model-account-protocol.ets";
import { cache } from "./model-account-port-loader";

const managedConfig: ModelAccountConfigView = { enabled: true, modelAccountOnly: true };

describe("Harmony model-account config cache", () => {
  it("publishes one real write, shares concurrent reads, and stops after unsubscribe", async () => {
    const store = new cache.ModelAccountConfigCache();
    const pending = deferred<ModelAccountConfigView>();
    let reads = 0;
    let notifications = 0;
    const off = store.subscribe(() => {
      notifications += 1;
    });
    const load = () => {
      reads += 1;
      return pending.promise;
    };
    const requests = Array.from({ length: 10 }, () => store.read("server:session", false, load));
    for (const request of requests) expect(request).toBe(requests[0]);
    expect(reads).toBe(1);
    expect(notifications).toBe(0);
    pending.resolve(managedConfig);
    expect(await Promise.all(requests)).toEqual(Array.from({ length: 10 }, () => managedConfig));
    expect(notifications).toBe(1);
    expect(store.cached("server:session")).toEqual(managedConfig);

    expect(await store.read("server:session", false, load)).toEqual(managedConfig);
    expect(reads).toBe(1);
    expect(notifications).toBe(1);
    off();
    await store.read("server:session", true, async () => ({ enabled: true }));
    expect(reads).toBe(1);
    expect(notifications).toBe(1);
  });

  it("notifies invalidation and shares no value or request across keys", async () => {
    const store = new cache.ModelAccountConfigCache();
    let notifications = 0;
    store.subscribe(() => {
      notifications += 1;
    });
    await store.read("one", false, async () => managedConfig);
    await store.read("two", false, async () => ({ enabled: false }));
    expect(store.cached("one")).toEqual(managedConfig);
    expect(store.cached("two")).toEqual({ enabled: false });
    expect(notifications).toBe(2);
    store.clear();
    expect(store.cached("one")).toBeNull();
    expect(store.cached("two")).toBeNull();
    expect(notifications).toBe(3);
    store.clear();
    expect(notifications).toBe(3);
  });

  it("releases a completed or failed single-flight before the next request", async () => {
    const flights = new cache.KeyedSingleFlight<string>();
    const first = deferred<string>();
    let reads = 0;
    const read = () => {
      reads += 1;
      return first.promise;
    };
    const one = flights.run("server:1:space", read);
    expect(flights.run("server:1:space", read)).toBe(one);
    const otherSession = flights.run("server:2:space", async () => "other session");
    const otherSpace = flights.run("server:1:other-space", async () => "other space");
    expect(otherSession).not.toBe(one);
    expect(otherSpace).not.toBe(one);
    expect(reads).toBe(1);
    first.resolve("ready");
    expect(await one).toBe("ready");
    expect(await otherSession).toBe("other session");
    expect(await otherSpace).toBe("other space");
    expect(await flights.run("server:1:space", async () => "next")).toBe("next");

    const failure = deferred<string>();
    const failed = flights.run("failure", () => failure.promise);
    failure.reject(new Error("offline"));
    await expect(failed).rejects.toThrow("offline");
    expect(await flights.run("failure", async () => "recovered")).toBe("recovered");
  });
});
