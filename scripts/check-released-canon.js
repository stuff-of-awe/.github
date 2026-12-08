// SPDX-License-Identifier: MPL-2.0
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const standards = "https://github.com/metadatastician/standards.git";
const spine = "https://github.com/hyperpolymath/rsr-template-repo.git";
const order = "spine-adopts-then-canon-releases";
const digest = /^[0-9a-f]{64}$/;
const commit = /^(?!0{40}$)[0-9a-f]{40}$/;
const sha256 = bytes => createHash("sha256").update(bytes).digest("hex");

function requireValue(condition, message) {
  if (!condition) throw new Error(message);
}

function run(executable, args) {
  const result = Bun.spawnSync([executable, ...args], {
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });
  if (!result.success) {
    throw new Error(result.stderr.toString().trim() || executable + " failed");
  }
  return result.stdout;
}

function pin(deed) {
  function field(key) {
    return run("/bin/bash", ["--", join(import.meta.dir, "deed-field.sh"),
      "--unique-string", deed, "canon", key]).toString("utf8").replace(/\n$/, "");
  }
  const version = field("version");
  requireValue(/^\d+\.\d+\.\d+$/.test(version), "invalid deed canon version");
  requireValue(field("order") === order, "deed must require spine adoption first");
  return { version, criteria: field("criteria-sha256"), gates: field("gates-sha256") };
}

function git(repo, ...args) {
  return run("/usr/bin/git", ["-C", repo, ...args]);
}

function fetchMain(repo, remote, refs = []) {
  mkdirSync(repo);
  git(repo, "init", "--bare", "--quiet");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "fetch", "--quiet", "--no-tags", "--filter=tree:0", "origin",
    "refs/heads/main:refs/remotes/origin/main", ...refs);
}

function ancestor(repo, before, after, diagnostic) {
  try {
    git(repo, "merge-base", "--is-ancestor", before, after);
  } catch {
    throw new Error(diagnostic);
  }
}

// The draft split-candidates section contains non-TOML sentinel values.
// Parse only the three release tables, including their multiline inline records.
function releaseTables(bytes) {
  const tables = [];
  let selected = false;
  for (const line of bytes.toString("utf8").split(/\r?\n/)) {
    if (/^\s*\[/.test(line)) {
      selected = /^\s*\[canon(?:\.artifacts|\.lockstep)?\]\s*(?:#.*)?$/.test(line);
    }
    if (selected) tables.push(line);
  }
  return Bun.TOML.parse(tables.join("\n")).canon;
}

export function verify(deed, lockDigest, canonRemote = standards, spineRemote = spine) {
  const declared = pin(deed);
  const tag = "canon-v" + declared.version;
  const scratch = mkdtempSync(join(tmpdir(), "canon-release-"));
  const canon = join(scratch, "standards");
  const reference = join(scratch, "spine");
  try {
    try {
      fetchMain(canon, canonRemote, [`refs/tags/${tag}:refs/tags/${tag}`]);
    } catch (error) {
      throw new Error(`draft canon, release unavailable: could not fetch ${tag}: ${error.message}`);
    }
    const published = git(canon, "rev-parse", `refs/tags/${tag}^{commit}`).toString().trim();
    ancestor(canon, published, "origin/main", "release tag is outside standards main");
    const bytes = git(canon, "show", published + ":canon.lock");
    const lock = releaseTables(bytes);
    requireValue(lock?.status === "stable", "draft canon, release unavailable: stable lock required");
    requireValue(digest.test(lockDigest) && sha256(bytes) === lockDigest, "release lock SHA-256 mismatch");
    requireValue(lock.version === declared.version && lock.tag === tag, "release version or tag mismatch");
    requireValue(commit.test(lock.commit) && lock.commit !== published, "invalid release source commit");
    ancestor(canon, lock.commit, published, "release source must precede publication");
    requireValue(lock.lockstep?.order === order && commit.test(lock.spine_commit),
      "release requires a prior spine adoption");

    fetchMain(reference, spineRemote);
    ancestor(reference, lock.spine_commit, "origin/main", "recorded adoption is outside spine main");
    const adoptedDeed = join(scratch, "adopted.deed");
    writeFileSync(adoptedDeed, git(reference, "show", lock.spine_commit + ":rsr-template-repo_chora.deed"));
    const adopted = pin(adoptedDeed);
    requireValue(adopted.version === declared.version, "spine had not adopted this version");
    for (const slot of ["criteria", "gates"]) {
      const artifact = lock.artifacts?.[slot];
      requireValue(typeof artifact?.sha256 === "string" && digest.test(artifact.sha256),
        `malformed ${slot} SHA-256 in release`);
      requireValue(artifact.sha256 === adopted[slot], `spine had not adopted ${slot}`);
      requireValue(artifact.sha256 === declared[slot], `deed ${slot} SHA-256 mismatch`);
      for (const revision of [lock.commit, published]) {
        requireValue(sha256(git(canon, "show", revision + ":" + artifact.path)) === artifact.sha256,
          `${slot} bytes at ${revision} differ from release lock`);
      }
    }
    return `${tag} at ${published}, adopted by spine at ${lock.spine_commit}`;
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (import.meta.main) {
  try {
    console.log(verify("github_chora.deed", process.env.CANON_LOCK_SHA256));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
