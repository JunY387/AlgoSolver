// node --experimental-strip-types --test scripts/test-relay-import.mjs
import assert from "node:assert/strict";
import test from "node:test";
import { strToU8, zipSync } from "fflate";
import { importDocument } from "../app/relay/background/import-document.ts";

// Generate a minimal in-memory PDF. No uploaded documents or network calls.
function pdf(text) {
  const contents = text ? `BT /F1 14 Tf 50 730 Td (${text}) Tj ET` : "";
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    `<< /Length ${contents.length} >>\nstream\n${contents}\nendstream`,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ];
  let body = "%PDF-1.4\n";
  let offsets = "";
  objects.forEach((obj, i) => {
    offsets += `${String(body.length).padStart(10, "0")} 00000 n \n`;
    body += `${i + 1} 0 obj\n${obj}\nendobj\n`;
  });
  const xref = body.length;
  body += `xref\n0 6\n0000000000 65535 f \n${offsets}trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return new File([body], "test.PDF", { type: "application/pdf" });
}

test("PDF imports text, retains the original file and flags scans", async () => {
  const file = pdf("Sample resume");
  assert.equal(await importDocument(file), "Sample resume");
  assert.ok((await file.text()).startsWith("%PDF-"));
  await assert.rejects(importDocument(pdf("")), /扫描件/);
  await assert.rejects(importDocument(new File(["broken"], "bad.pdf")), /PDF/);
});

function docx(xml) {
  return new File([zipSync({
    "word/document.xml": strToU8(xml),
    "word/_rels/document.xml.rels": strToU8("Never import relationship targets"),
  })], "sample.docx");
}

test("DOCX extracts just the main text in reading order", async () => {
  const file = docx(`<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
    <w:body>
      <w:p><w:r><w:t>开发</w:t><w:t>工程师</w:t><w:tab/><w:t>R&amp;D</w:t></w:r></w:p>
      <w:p><w:r><w:t>Projects</w:t><w:br/><w:t>One</w:t></w:r></w:p>
    </w:body>
  </w:document>`);
  assert.equal(await importDocument(file), "开发工程师\tR&D\nProjects\nOne");
});

test("DOCX rejects doctypes, excessive decompressed XML and malformed archives", async () => {
  await assert.rejects(importDocument(docx("<!DOCTYPE doc><doc/>")), /文档定义/);
  await assert.rejects(importDocument(docx("x".repeat(5 * 1024 * 1024 + 1))), /过大/);
  await assert.rejects(importDocument(new File(["invalid"], "x.docx")), /无法读取/);
});

test("Text import accepts UTF-8 and UTF-16 with BOM and normalizes whitespace", async () => {
  assert.equal(await importDocument(new File(["\ufeffProject\r\n简历\r\n"], "cv.md")), "Project\n简历");
  const utf16 = new Uint8Array([0xff, 0xfe, 65, 0, 66, 0]);
  assert.equal(await importDocument(new File([utf16], "cv.TXT")), "AB");
});

test("Unsupported, empty, binary, invalidly encoded and oversized files are rejected", async () => {
  await assert.rejects(importDocument(new File(["<p>bad</p>"], "test.html")), /请选择/);
  await assert.rejects(importDocument(new File(["  "], "empty.md")), /没有可用/);
  await assert.rejects(importDocument(new File(["\0"], "binary.txt")), /乱码/);
  await assert.rejects(importDocument(new File([new Uint8Array([0xc3])], "bad.md")), /UTF-8/);
  await assert.rejects(importDocument(new File(["测".repeat(33000)], "big.txt")), /96 KiB/);
  await assert.rejects(importDocument(new File([new Uint8Array(5 * 1024 * 1024 + 1)], "big.pdf")), /5 MiB/);
});
