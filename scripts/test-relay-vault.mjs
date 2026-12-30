import assert from "node:assert/strict";
import test from "node:test";
import { randomBytes } from "node:crypto";
import {
  deriveKeys, emptyContents, encode, importBackup, openEnvelope, seal, validate,
} from "../app/relay/background/vault.ts";

function sample() {
  const data = emptyContents();
  data.profile.education = "模拟学校 · Computer Engineering";
  data.profile.resume = "Built garden sensors for a class.";
  data.profile.projects = [{ name: "Sprout", url: "https://example.org/seed", description: "A demo for horticulture." }];
  data.attachment = { name: "fictional.md", base64: encode(randomBytes(50000)) };
  return data;
}

test("an encrypted backup restores the editable notes and original attachment on a different page", async () => {
  const password = randomBytes(20).toString("hex");
  const keys = await deriveKeys(password);
  const data = sample();
  const packet = { format: "relay-background-v1", revision: 3, ...await seal(data, keys) };
  const json = JSON.stringify(packet);
  for (const text of [password, keys.proof, data.profile.resume, data.attachment.name, data.attachment.base64]) {
    assert.equal(json.includes(text), false);
  }
  const reloaded = await deriveKeys(password, packet.salt);
  assert.equal(reloaded.proof, keys.proof);
  assert.equal(reloaded.key.extractable, false);
  const restored = await importBackup(new File([json], "relay.json"), password);
  assert.deepEqual(restored, data);
  const updated = await seal(restored, reloaded);
  assert.notEqual(packet.iv, updated.iv);
  assert.notEqual(packet.ciphertext, updated.ciphertext);
});

test("invalid credentials and damaged backups never return partial profile text", async () => {
  const keys = await deriveKeys(randomBytes(16).toString("hex"));
  const box = { ...await seal(sample(), keys), revision: 1 };
  await assert.rejects(openEnvelope(box, await deriveKeys("unrelated password", keys.salt)), /密码/);
  const modified = { ...box, ciphertext: (box.ciphertext[0] === "A" ? "B" : "A") + box.ciphertext.slice(1) };
  await assert.rejects(openEnvelope(modified, keys), /损坏/);
  await assert.rejects(deriveKeys("short"), /密码/);
});

test("reject oversized text, empty data, malformed URLs and unsupported attachments", () => {
  assert.throws(() => validate(emptyContents()), /先添加/);
  const data = sample();
  data.profile.projects[0].url = "javascript:void(0)";
  assert.throws(() => validate(data), /链接/);
  data.profile.projects[0].url = "https://private:credentials@example.org";
  assert.throws(() => validate(data), /链接/);
  data.profile.projects = [];
  data.profile.resume = "测".repeat(55000);
  assert.throws(() => validate(data), /160/);
  data.profile.resume = "education";
  data.attachment.name = "../resume.md";
  assert.throws(() => validate(data), /附件/);
});
