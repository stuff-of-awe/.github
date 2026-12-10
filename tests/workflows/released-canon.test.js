// SPDX-License-Identifier: MPL-2.0
import { afterEach, beforeEach, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { verify } from "../../scripts/check-released-canon.js";

const hash = value => createHash("sha256").update(value).digest("hex");
const criteria = hash("criteria bytes");
const gates = hash("gate bytes");
const tag = "canon-v2.1.5";
const order = "spine-adopts-then-canon-releases";
let root, canon, spine, deed, source, adoption;

function git(repo, ...args) {
  return execFileSync("git", ["-C", repo, "-c", "user.name=Fixture", "-c",
    "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
    "-c", "tag.gpgsign=false", ...args], { encoding: "utf8" }).trim();
}

function record(repo) {
  git(repo, "add", ".");
  git(repo, "commit", "--quiet", "-m", "fixture");
  return git(repo, "rev-parse", "HEAD");
}

function declaration(version = "2.1.5") {
  return `(repo-deed (canon :version "${version}" :criteria-sha256 "${criteria}"
    :gates-sha256 "${gates}" :order "${order}"))\n`;
}

function publish({ status = "stable", version = "2.1.5", gateHash = gates,
                   spineCommit = adoption, sourceCommit = source, releaseOrder = order } = {}) {
  const lock = `[canon]
version = "${version}"
status = "${status}" # draft | stable
tag = "${tag}"
commit = "${sourceCommit}"
spine_commit = "${spineCommit}"
[canon.artifacts]
criteria = { path = "criteria",
             sha256 = "${criteria}" }
gates = { path = "gates", sha256 = "${gateHash}" }
[canon.split-candidates]
unused = { target_repo = null }
[canon.lockstep]
order = "${releaseOrder}"
`;
  writeFileSync(join(canon, "canon.lock"), lock);
  record(canon);
  git(canon, "tag", "-a", tag, "-m", "fixture publication");
  return hash(lock);
}

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "canon-test-"));
  canon = join(root, "canon");
  spine = join(root, "spine");
  deed = join(root, "consumer.deed");
  for (const path of [canon, spine]) {
    mkdirSync(path);
    git(path, "init", "--quiet", "--initial-branch=main");
  }
  writeFileSync(join(canon, "criteria"), "criteria bytes");
  writeFileSync(join(canon, "gates"), "gate bytes");
  source = record(canon);
  writeFileSync(join(spine, "rsr-template-repo_chora.deed"), declaration());
  adoption = record(spine);
  writeFileSync(deed, declaration());
});
afterEach(() => rmSync(root, { recursive: true, force: true }));

const check = digest => verify(deed, digest, canon, spine);

test("uses the published bytes while main advances to a draft", () => {
  const digest = publish();
  writeFileSync(join(canon, "canon.lock"), '[canon]\nstatus = "draft"');
  record(canon);
  expect(check(digest)).toContain(tag);
});
test("unavailable release fails", () => {
  expect(() => check(criteria)).toThrow("draft canon, release unavailable");
});
test("a tag on a mismatched draft fails", () => {
  const digest = publish({ status: "draft", version: "2.1.6" });
  expect(() => check(digest)).toThrow("draft canon, release unavailable");
});
test("a malformed declared release digest fails", () => {
  const digest = publish({ gateHash: "g".repeat(64) });
  expect(() => check(digest)).toThrow("malformed gates SHA-256");
});
test("a changed lock fails its independent pin", () => {
  publish();
  expect(() => check(gates)).toThrow("release lock SHA-256 mismatch");
});
test("publication must use the adopted revision", () => {
  writeFileSync(join(spine, "rsr-template-repo_chora.deed"), declaration("2.1.4"));
  const stale = record(spine);
  const digest = publish({ spineCommit: stale });
  expect(() => check(digest)).toThrow("spine had not adopted");
});
test("release must declare spine-first ordering", () => {
  const digest = publish({ releaseOrder: "canon-first" });
  expect(() => check(digest)).toThrow("requires a prior spine adoption");
});
test("a tag on an unmerged proposal fails", () => {
  git(canon, "checkout", "--quiet", "-b", "proposal");
  const digest = publish();
  expect(() => check(digest)).toThrow("outside standards main");
});
test("a zero source commit fails", () => {
  const digest = publish({ sourceCommit: "0".repeat(40) });
  expect(() => check(digest)).toThrow("invalid release source");
});
test("declared hashes are checked against release bytes", () => {
  writeFileSync(join(canon, "gates"), "other bytes");
  const digest = publish();
  expect(() => check(digest)).toThrow("differ from release lock");
});
test("a duplicate canon clause cannot supply a pin", () => {
  writeFileSync(deed, declaration().replace("(repo-deed", '(repo-deed (canon :version "2.1.4")'));
  expect(() => check(publish())).toThrow();
});
