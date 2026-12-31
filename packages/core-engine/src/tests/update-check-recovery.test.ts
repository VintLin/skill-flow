import { randomUUID } from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { StateStore } from "@skill-flow/storage/state-store";
import { UpdateCheckCacheStore } from "@skill-flow/storage/update-check-cache-store";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import { SourceCheckoutService } from "../services/source-checkout-service.js";
import { SourceUpdateCheckService } from "../services/source-update-check-service.js";
import { useSkillFlowSandbox } from "./test-helpers.js";

describe("interrupted update checks", () => {
  const sandbox = useSkillFlowSandbox();
  let checker: SourceUpdateCheckService;
  let work: string;
  const deadPid = 1234567;
  const abandoned = () => `check-${deadPid}-${randomUUID()}`;

  beforeEach(async () => {
    const stateStore = new StateStore(sandbox.stateRoot);
    await stateStore.init();
    checker = new SourceUpdateCheckService({
      stateStore,
      checkoutService: new SourceCheckoutService({ sourceRoot: path.join(sandbox.stateRoot, "source") }),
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

  test("does not follow a redirected workspace root", async () => {
    const outside = path.join(sandbox.sandboxRoot, "outside");
    const protectedDir = await leftover(outside, abandoned());
    await fs.mkdir(path.dirname(work), { recursive: true });
    await fs.symlink(outside, work, "junction");
    await checker.check();
    expect(await fs.readFile(path.join(protectedDir, "payload"), "utf8")).toBe("keep");
  });
});
