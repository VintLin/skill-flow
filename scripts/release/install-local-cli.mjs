import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(fileURLToPath(new URL("../..", import.meta.url)));
const cliRoot = path.join(repoRoot, "apps", "cli");
const cliPackageJson = JSON.parse(await fs.readFile(path.join(cliRoot, "package.json"), "utf8"));
const expectedVersion = cliPackageJson.version;

const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), "skill-flow-local-pack-"));
try {
  console.log(`Building workspace for skill-flow@${expectedVersion}...`);
  execFileSync("npm", ["run", "build"], { cwd: repoRoot, stdio: "inherit" });

  console.log("Packing apps/cli tarball into temporary directory...");
  const packOutput = execFileSync(
    "npm",
    ["pack", "--pack-destination", tmpDir, "--json"],
    { cwd: cliRoot, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] },
  );
  const packed = JSON.parse(packOutput);
  const filename = Array.isArray(packed) ? packed[0]?.filename : packed?.filename;
  if (!filename) {
    throw new Error(`Unable to determine packed tarball filename from npm pack output: ${packOutput}`);
  }
  const tarballPath = path.join(tmpDir, filename);

  console.log(`Installing ${filename} globally...`);
  execFileSync("npm", ["install", "-g", tarballPath], { cwd: repoRoot, stdio: "inherit" });

  const installedVersion = execFileSync("skill-flow", ["--version"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  }).trim();

  if (installedVersion !== expectedVersion) {
    throw new Error(
      `Global skill-flow version mismatch after install: expected ${expectedVersion}, got ${installedVersion}`,
    );
  }

  const contractRaw = execFileSync("skill-flow", ["contract", "--json"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  const contract = JSON.parse(contractRaw);
  if (!contract.ok || contract.data?.cliVersion !== expectedVersion) {
    throw new Error("Global skill-flow contract --json verification failed.");
  }

  console.log(`Verified global skill-flow@${installedVersion} (${contract.data.commands.length} CLI commands).`);
} finally {
  await fs.rm(tmpDir, { recursive: true, force: true });
}
