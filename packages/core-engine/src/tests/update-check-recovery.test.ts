import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { SourceAuthorityService } from "../services/source-authority-service.js";
import { SourceCheckoutService } from "../services/source-checkout-service.js";
import { SourceUpdateCheckService } from "../services/source-update-check-service.js";
import { createRepo, skillDoc, useSkillFlowSandbox } from "./test-helpers.js";

describe("interrupted update checks", () => {
  const sandbox = useSkillFlowSandbox();
  let checkoutService: SourceCheckoutService;
  let stateStore: StateStore;
  let checker: SourceUpdateCheckService;
  let work: string;
  const deadPid = 1234567;
  const abandoned = () => `check-${deadPid}-${randomUUID()}`;

  beforeEach(async () => {
    stateStore = new StateStore(sandbox.stateRoot);
    await stateStore.init();
    checkoutService = new SourceCheckoutService({ sourceRoot: path.join(sandbox.stateRoot, "source") });
    checker = new SourceUpdateCheckService({
      stateStore,
      checkoutService,
      cacheStore: new UpdateCheckCacheStore(sandbox.stateRoot),
    });
    work = path.join(sandbox.stateRoot, "catalog", "update-checks", "work");
    vi.spyOn(process, "kill").mockImplementation((pid, signal) => {
      if (signal !== 0) throw new Error("Unexpected signal");
      if (pid === deadPid) throw Object.assign(new Error(), { code: "ESRCH" });
      if (pid === process.pid) return true;
      throw Object.assign(new Error(), { code: "EPERM" });
    });
  });

  afterEach(() => { vi.restoreAllMocks(); });

  async function leftover(root: string, name: string) {
    const dir = path.join(root, name);
    await fs.mkdir(dir, { recursive: true });
    await fs.writeFile(path.join(dir, "payload"), "keep");
    const old = new Date(Date.now() - 24 * 60 * 60_000);
    await fs.utimes(dir, old, old);
    return dir;
  }

  test("only reclaims old work owned by a missing process, never during preview", async () => {
    const stale = await leftover(work, abandoned());
    const recent = await leftover(work, abandoned());
    await fs.utimes(recent, new Date(), new Date());
    const keep = [
      recent,
      await leftover(work, `check-${process.pid}-${randomUUID()}`),
      await leftover(work, `check-1234568-${randomUUID()}`),
      await leftover(work, "check-1234567-unrelated"),
      await leftover(work, `update-${deadPid}-${randomUUID()}`),
      await leftover(path.join(sandbox.stateRoot, "source", "git"), `.${abandoned()}`),
      await leftover(path.dirname(work), "git-objects"),
    ];
    const link = path.join(work, abandoned());
    await fs.symlink(keep[0]!, link, "junction");
    await fs.symlink(keep[0]!, path.join(stale, "linked"), "junction");
    await fs.utimes(stale, new Date(0), new Date(0));

    expect((await checker.check({ persistCache: false })).ok).toBe(true);
    await expect(fs.stat(stale)).resolves.toBeDefined();
    expect((await checker.check()).ok).toBe(true);
    await expect(fs.stat(stale)).rejects.toMatchObject({ code: "ENOENT" });
    expect((await fs.lstat(link)).isSymbolicLink()).toBe(true);
    for (const dir of keep) expect(await fs.readFile(path.join(dir, "payload"), "utf8")).toBe("keep");
  });

  test("cleans the whole workspace even if preparing a Git source throws", async () => {
    const repo = await createRepo(sandbox.sandboxRoot, { "test/SKILL.md": skillDoc("test", "Example") });
    const authority = new SourceAuthorityService({ stateStore, checkoutService });
    expect((await authority.addSource(pathToFileURL(repo).href)).ok).toBe(true);
    const lock = await fs.readFile(path.join(sandbox.stateRoot, "lock.json"));
    const prepare = checkoutService.prepareSourceCheckout.bind(checkoutService);
    let interrupted: string | undefined;
    vi.spyOn(checkoutService, "prepareSourceCheckout").mockImplementationOnce(async (locator, input) => {
      const result = await prepare(locator, input);
      if (!result.ok) throw new Error("Fixture failed");
      interrupted = result.data.checkoutPath;
      throw new Error("interrupted");
    });

    expect(await checker.check()).toMatchObject({ ok: true, data: { items: [{ status: "check-failed" }] } });
    expect(interrupted).toBeDefined();
    await expect(fs.stat(interrupted!)).rejects.toMatchObject({ code: "ENOENT" });
    expect(await fs.readdir(work)).toEqual([]);
    expect(await checker.check()).toMatchObject({ ok: true, data: { items: [{ status: "up-to-date" }] } });
    expect(await fs.readdir(work)).toEqual([]);
    expect(await fs.readFile(path.join(sandbox.stateRoot, "lock.json"))).toEqual(lock);
  });

  test.each(["catalog", "update-checks", "work"])("does not follow a redirected %s directory", async (part) => {
    const outside = path.join(sandbox.sandboxRoot, "outside");
    const parts = ["catalog", "update-checks", "work"];
    const split = parts.indexOf(part) + 1;
    const link = path.join(sandbox.stateRoot, ...parts.slice(0, split));
    const protectedDir = await leftover(path.join(outside, ...parts.slice(split)), abandoned());
    await fs.mkdir(path.dirname(link), { recursive: true });
    await fs.symlink(outside, link, "junction");
    expect((await checker.check()).ok).toBe(false);
    expect(await fs.readFile(path.join(protectedDir, "payload"), "utf8")).toBe("keep");
  });
});
