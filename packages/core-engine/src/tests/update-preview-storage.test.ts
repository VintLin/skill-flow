import fs from "node:fs/promises";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { describe, expect, test, vi } from "vitest";
import { SourceAuthorityService } from "../services/source-authority-service.js";
import { SourceCheckoutService } from "../services/source-checkout-service.js";
import { SourceUpdateCheckService } from "../services/source-update-check-service.js";
import { createRepo, skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

describe("update preview storage", () => {
  const sandbox = useSkillFlowSandbox();

  test("keeps snapshots outside managed state and releases them even if preparation throws", async () => {
    const stateStore = new StateStore(sandbox.stateRoot);
    const sourceRoot = path.join(sandbox.stateRoot, "source");
    const checkoutService = new SourceCheckoutService({ sourceRoot });
    const cacheStore = new UpdateCheckCacheStore(sandbox.stateRoot);
    const repo = await createRepo(sandbox.sandboxRoot, { "test/SKILL.md": skillDoc("test", "Example") });
    const authority = new SourceAuthorityService({ stateStore, checkoutService });
    expect((await authority.addSource(pathToFileURL(repo).href)).ok).toBe(true);
    const check = new SourceUpdateCheckService({ stateStore, checkoutService, cacheStore });
    const before = await fs.readdir(sandbox.stateRoot, { recursive: true });
    const prepare = checkoutService.prepareSourceCheckout.bind(checkoutService);
    let snapshot = "";
    vi.spyOn(checkoutService, "prepareSourceCheckout").mockImplementationOnce(async (...args) => {
      const result = await prepare(...args);
      if (!result.ok) throw new Error("Could not prepare the fixture");
      snapshot = await fs.realpath(result.data.checkoutPath);
      throw new Error("Interrupted after checkout");
    });

    expect(await check.check({ persistCache: false })).toMatchObject({
      ok: true, data: { items: [{ status: "check-failed" }] },
    });
    expect(snapshot).not.toBe("");
    expect(snapshot.startsWith(await fs.realpath(sandbox.stateRoot) + path.sep)).toBe(false);
    await expect(fs.stat(snapshot)).rejects.toMatchObject({ code: "ENOENT" });
    expect(await check.check({ persistCache: false })).toMatchObject({
      ok: true, data: { items: [{ status: "up-to-date" }] },
    });
    expect((await fs.readdir(sandbox.stateRoot, { recursive: true })).sort()).toEqual(before.sort());
  });
});
