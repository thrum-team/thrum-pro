import test from "node:test"
import assert from "node:assert/strict"
import fs from "fs"
import os from "os"
import path from "path"
import { installAssets, retireRemovedSkills, sanitizeSkillsSubdir } from "./installer.js"

const ctx = { client: { app: { log: async () => {} } } } as any

function withConfig(fn: (dir: string) => Promise<void>) {
  return async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "oc-inst-"))
    const prevXdg = process.env.XDG_CONFIG_HOME
    const prevHome = process.env.HOME
    process.env.XDG_CONFIG_HOME = dir
    process.env.HOME = dir
    try {
      await fn(path.join(dir, "opencode"))
    } finally {
      if (prevXdg === undefined) delete process.env.XDG_CONFIG_HOME
      else process.env.XDG_CONFIG_HOME = prevXdg
      if (prevHome === undefined) delete process.env.HOME
      else process.env.HOME = prevHome
      fs.rmSync(dir, { recursive: true })
    }
  }
}

const pkgVersion = JSON.parse(
  fs.readFileSync(path.resolve(import.meta.dirname, "..", "package.json"), "utf8"),
).version

const sampleSkill = fs
  .readdirSync(path.resolve(import.meta.dirname, "..", "assets", "skills"), { withFileTypes: true })
  .filter((d) => d.isDirectory() && d.name !== "thrum" && d.name !== "adversarial-critique")
  .map((d) => d.name)
  .sort()[0]
assert.ok(sampleSkill, "assets/skills must ship at least one non-thrum skill")

test("open-core: flat skills/<name>, marker in skills/thrum", withConfig(async (cfg) => {
  await installAssets(ctx, { skillsSubdir: "thrum" })
  assert.ok(fs.existsSync(path.join(cfg, "skills", "thrum", ".thrum-plugin-version")))
  assert.ok(fs.existsSync(path.join(cfg, "skills", sampleSkill)))
  assert.ok(!fs.existsSync(path.join(cfg, "skills", "thrum-pro")))
  assert.equal(fs.readFileSync(path.join(cfg, "skills", "thrum", ".thrum-plugin-flavor"), "utf8"), "open-core")
}))

test("pro: skills nested under skills/thrum-pro, marker there", withConfig(async (cfg) => {
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  const v = fs.readFileSync(path.join(cfg, "skills", "thrum-pro", ".thrum-plugin-version"), "utf8")
  assert.equal(v, pkgVersion)
  assert.ok(fs.existsSync(path.join(cfg, "skills", "thrum-pro", sampleSkill)))
  assert.ok(!fs.existsSync(path.join(cfg, "skills", sampleSkill)))
  assert.equal(fs.readFileSync(path.join(cfg, "skills", "thrum-pro", ".thrum-plugin-flavor"), "utf8"), "pro")
}))

test("pro: leaves an existing skills/thrum install untouched", withConfig(async (cfg) => {
  const legacy = path.join(cfg, "skills", "thrum")
  fs.mkdirSync(legacy, { recursive: true })
  fs.writeFileSync(path.join(legacy, ".thrum-plugin-version"), "9.9.9")
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.equal(fs.readFileSync(path.join(legacy, ".thrum-plugin-version"), "utf8"), "9.9.9")
}))

test("invalid subdir falls back to default", () => {
  for (const bad of ["../evil", "a/b", "", "..", ".", undefined]) {
    assert.equal(sanitizeSkillsSubdir(bad), "thrum")
  }
  assert.equal(sanitizeSkillsSubdir("thrum-pro"), "thrum-pro")
})

function seedLegacy(cfg: string, marker: { version?: string; flavor?: string }) {
  const skills = path.join(cfg, "skills")
  const thrumDir = path.join(skills, "thrum")
  fs.mkdirSync(thrumDir, { recursive: true })
  if (marker.version !== undefined) fs.writeFileSync(path.join(thrumDir, ".thrum-plugin-version"), marker.version)
  if (marker.flavor !== undefined) fs.writeFileSync(path.join(thrumDir, ".thrum-plugin-flavor"), marker.flavor)
  for (const n of [sampleSkill, "adversarial-critique", "user-own-skill"]) {
    fs.mkdirSync(path.join(skills, n), { recursive: true })
    fs.writeFileSync(path.join(skills, n, "SKILL.md"), "stale")
  }
  return skills
}

test("pro: legacy flavor=pro removes matching flat dirs, keeps others", withConfig(async (cfg) => {
  const skills = seedLegacy(cfg, { version: "0.1.16", flavor: "pro" })
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.ok(!fs.existsSync(path.join(skills, sampleSkill)))
  assert.ok(!fs.existsSync(path.join(skills, "adversarial-critique")))
  assert.ok(fs.existsSync(path.join(skills, "user-own-skill", "SKILL.md")))
  assert.ok(!fs.existsSync(path.join(skills, "thrum", ".thrum-plugin-version")))
  assert.ok(!fs.existsSync(path.join(skills, "thrum", ".thrum-plugin-flavor")))
  assert.ok(fs.existsSync(path.join(skills, "thrum-pro", sampleSkill)))
}))

test("pro: legacy 0.1.16 without flavor is removed", withConfig(async (cfg) => {
  const skills = seedLegacy(cfg, { version: "0.1.16" })
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.ok(!fs.existsSync(path.join(skills, sampleSkill)))
  assert.ok(fs.existsSync(path.join(skills, "user-own-skill")))
  assert.ok(!fs.existsSync(path.join(skills, "thrum", ".thrum-plugin-version")))
}))

test("pro: legacy 0.3.105 without flavor removes nothing", withConfig(async (cfg) => {
  const skills = seedLegacy(cfg, { version: "0.3.105" })
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.ok(fs.existsSync(path.join(skills, sampleSkill, "SKILL.md")))
  assert.ok(fs.existsSync(path.join(skills, "thrum", ".thrum-plugin-version")))
}))

test("pro: legacy flavor=open-core removes nothing", withConfig(async (cfg) => {
  const skills = seedLegacy(cfg, { version: "0.1.16", flavor: "open-core" })
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.ok(fs.existsSync(path.join(skills, sampleSkill, "SKILL.md")))
  assert.ok(fs.existsSync(path.join(skills, "thrum", ".thrum-plugin-flavor")))
}))

test("open-core build: existing flat install is not cleaned", withConfig(async (cfg) => {
  const skills = seedLegacy(cfg, { version: "0.1.16", flavor: "pro" })
  await installAssets(ctx, { skillsSubdir: "thrum" })
  assert.ok(fs.existsSync(path.join(skills, "user-own-skill", "SKILL.md")))
  assert.equal(fs.readFileSync(path.join(skills, "thrum", ".thrum-plugin-flavor"), "utf8"), "open-core")
}))

test("pro: retires leftover skill folder with nested content, keeps shipped skills", withConfig(async (cfg) => {
  const proRoot = path.join(cfg, "skills", "thrum-pro")
  const stale = path.join(proRoot, "retired-old-skill")
  fs.mkdirSync(path.join(stale, "refs"), { recursive: true })
  fs.writeFileSync(path.join(stale, "SKILL.md"), "# Old Skill\n")
  fs.writeFileSync(path.join(stale, "refs", "guide.txt"), "nested content")

  await installAssets(ctx, { skillsSubdir: "thrum-pro" })

  assert.ok(!fs.existsSync(stale), "leftover folder should be removed from skills/thrum-pro")
  assert.ok(fs.existsSync(path.join(proRoot, sampleSkill)), "shipped skill should stay in place")

  const retiredBase = path.join(cfg, "thrum-retired-skills")
  const batches = fs.readdirSync(retiredBase)
  assert.equal(batches.length, 1)
  assert.ok(batches[0].startsWith(`${pkgVersion}-`), `expected batch dir to start with ${pkgVersion}-, got ${batches[0]}`)

  const moved = path.join(retiredBase, batches[0], "retired-old-skill")
  assert.equal(fs.readFileSync(path.join(moved, "SKILL.md"), "utf8"), "# Old Skill\n")
  assert.equal(fs.readFileSync(path.join(moved, "refs", "guide.txt"), "utf8"), "nested content")
}))

test("pro: second run with no leftovers creates no new retirement dir", withConfig(async (cfg) => {
  const proRoot = path.join(cfg, "skills", "thrum-pro")
  const stale = path.join(proRoot, "retired-old-skill")
  fs.mkdirSync(stale, { recursive: true })
  fs.writeFileSync(path.join(stale, "SKILL.md"), "old")

  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  const retiredBase = path.join(cfg, "thrum-retired-skills")
  const firstBatches = fs.readdirSync(retiredBase)
  assert.equal(firstBatches.length, 1)

  // Re-run at same version: no-op
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.deepEqual(fs.readdirSync(retiredBase), firstBatches)

  // Simulate a subsequent version install with no leftovers: no new/empty retirement dir
  fs.writeFileSync(path.join(proRoot, ".thrum-plugin-version"), "0.0.1")
  await installAssets(ctx, { skillsSubdir: "thrum-pro" })
  assert.deepEqual(fs.readdirSync(retiredBase), firstBatches)
}))

test("retireRemovedSkills: empty shipped set moves nothing", withConfig(async (cfg) => {
  const proRoot = path.join(cfg, "skills", "thrum-pro")
  const leftover = path.join(proRoot, "keep-me")
  fs.mkdirSync(leftover, { recursive: true })
  fs.writeFileSync(path.join(leftover, "SKILL.md"), "intact")

  await retireRemovedSkills(cfg, proRoot, pkgVersion, new Set<string>(), async () => {})

  assert.equal(fs.readFileSync(path.join(leftover, "SKILL.md"), "utf8"), "intact")
  assert.ok(!fs.existsSync(path.join(cfg, "thrum-retired-skills")))
}))

test("pro: sibling folder outside thrum-pro is untouched", withConfig(async (cfg) => {
  const custom = path.join(cfg, "skills", "custom-skill")
  fs.mkdirSync(custom, { recursive: true })
  fs.writeFileSync(path.join(custom, "SKILL.md"), "custom")

  await installAssets(ctx, { skillsSubdir: "thrum-pro" })

  assert.equal(fs.readFileSync(path.join(custom, "SKILL.md"), "utf8"), "custom")
  assert.ok(!fs.existsSync(path.join(cfg, "thrum-retired-skills")))
}))

test("open-core: flat install leaves other skill folders untouched and retires nothing", withConfig(async (cfg) => {
  const other = path.join(cfg, "skills", "some-other-skill")
  fs.mkdirSync(other, { recursive: true })
  fs.writeFileSync(path.join(other, "SKILL.md"), "other")

  await installAssets(ctx, { skillsSubdir: "thrum" })

  assert.equal(fs.readFileSync(path.join(other, "SKILL.md"), "utf8"), "other")
  assert.ok(!fs.existsSync(path.join(cfg, "thrum-retired-skills")))
}))

test("pro: unwritable thrum-retired-skills file logs failure and does not reject", withConfig(async (cfg) => {
  const proRoot = path.join(cfg, "skills", "thrum-pro")
  const stale = path.join(proRoot, "retired-old-skill")
  fs.mkdirSync(stale, { recursive: true })
  fs.writeFileSync(path.join(stale, "SKILL.md"), "keep-intact")
  fs.writeFileSync(path.join(cfg, "thrum-retired-skills"), "blocking file")

  const logs: Array<{ level: string; message: string }> = []
  const loggingCtx = {
    client: { app: { log: async (entry: { body: { level: string; message: string } }) => { logs.push(entry.body) } } },
  } as any

  await installAssets(loggingCtx, { skillsSubdir: "thrum-pro" })

  assert.equal(fs.readFileSync(path.join(stale, "SKILL.md"), "utf8"), "keep-intact")
  assert.ok(
    logs.some((e) => e.level === "warn" && e.message.includes("Failed to create retirement dir")),
    `expected warn failure log, got: ${logs.map((e) => `${e.level}:${e.message}`).join("; ")}`,
  )
}))

test("pro: per-folder rename failure logs error and still retires other leftovers", withConfig(async (cfg) => {
  const proRoot = path.join(cfg, "skills", "thrum-pro")
  const stuckDir = path.join(proRoot, "a-stuck-skill")
  const movableDir = path.join(proRoot, "movable-skill")
  fs.mkdirSync(stuckDir, { recursive: true })
  fs.mkdirSync(movableDir, { recursive: true })
  fs.writeFileSync(path.join(stuckDir, "SKILL.md"), "stuck-content")
  fs.writeFileSync(path.join(movableDir, "SKILL.md"), "movable-content")

  const logs: Array<{ level: string; message: string }> = []
  const loggingCtx = {
    client: { app: { log: async (entry: { body: { level: string; message: string } }) => { logs.push(entry.body) } } },
  } as any

  fs.chmodSync(stuckDir, 0o555)
  try {
    await installAssets(loggingCtx, { skillsSubdir: "thrum-pro" })
  } finally {
    fs.chmodSync(stuckDir, 0o755)
  }

  assert.equal(fs.readFileSync(path.join(stuckDir, "SKILL.md"), "utf8"), "stuck-content")
  assert.ok(!fs.existsSync(movableDir), "movable-skill should be removed from skills/thrum-pro")

  const retiredBase = path.join(cfg, "thrum-retired-skills")
  const batches = fs.readdirSync(retiredBase)
  assert.equal(batches.length, 1)
  assert.ok(batches[0].startsWith(`${pkgVersion}-`))
  assert.ok(!fs.existsSync(path.join(retiredBase, batches[0], "a-stuck-skill")))
  assert.equal(
    fs.readFileSync(path.join(retiredBase, batches[0], "movable-skill", "SKILL.md"), "utf8"),
    "movable-content",
  )
  assert.ok(
    logs.some((e) => e.level === "warn" && e.message.includes("Failed to retire skill a-stuck-skill")),
    `expected warn failure log, got: ${logs.map((e) => `${e.level}:${e.message}`).join("; ")}`,
  )
  assert.ok(
    logs.some((e) => e.level === "info" && e.message.includes("Retired removed skill movable-skill")),
    `expected info success log, got: ${logs.map((e) => `${e.level}:${e.message}`).join("; ")}`,
  )
}))
