import { expect, test } from "vitest";
import { deriveDisplayName } from "../utils/source-id.js";

test("URL display names never carry credentials, query strings or fragments", () => {
  for (const url of [
    "https://alice:secret@github.com/acme/demo.git?token=secret#branch",
    "ssh://alice:secret@git.example.org/acme/demo.git?key=/secret#secret",
    "custom://alice:secret@example.org/demo/?key=secret",
  ]) expect(deriveDisplayName(url)).toBe("demo");
  expect(deriveDisplayName("https://alice:secret@example.org?token=secret")).toBe("example.org");
});
