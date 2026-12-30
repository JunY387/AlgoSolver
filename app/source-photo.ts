import type { Box } from "./capture-conflicts";
// Bounded JPEGs for preview and multi-screen code reading. The solve workflow
// still uses its separate original capture and numbered transcription.
async function withSourceImage<T>(photo: Blob, processImage: (image: ImageBitmap | HTMLImageElement) => Promise<T | undefined>): Promise<T | undefined> {
  if (typeof document === "undefined" || !photo.size) return;
  let bitmap: ImageBitmap | undefined;
  let objectUrl: string | undefined;
  try {
    let image: ImageBitmap | HTMLImageElement;
    if (typeof createImageBitmap === "function") {
      bitmap = await createImageBitmap(photo).catch(() => undefined);
    }
    if (bitmap) image = bitmap;
    else {
      objectUrl = URL.createObjectURL(photo);
      const element = new Image();
      await new Promise<void>((resolve, reject) => {
        element.onload = () => resolve();
        element.onerror = reject;
        element.src = objectUrl!;
      });
      image = element;
    }
    if (image.width && image.height) return await processImage(image);
  } catch {
    // A preview failure must not discard a successfully recognized question.
  } finally {
    bitmap?.close();
    if (objectUrl) URL.revokeObjectURL(objectUrl);
  }
}

export async function sourcePhotoPreview(photo: Blob, readingCode = false): Promise<string | undefined> {
  const preview = await withSourceImage(photo, async image => {
    const canvas = document.createElement("canvas");
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    for (const [edge, quality] of [[1536, .82], [1280, .72], [1024, .64], [768, .55]]) {
      const scale = Math.min(1, edge / Math.max(image.width, image.height));
      canvas.width = Math.max(1, Math.round(image.width * scale));
      canvas.height = Math.max(1, Math.round(image.height * scale));
      ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
      const url = canvas.toDataURL("image/jpeg", quality);
      if (url.startsWith("data:image/jpeg;base64,") && url.length <= 180_000) return url;
    }
  });
  if (preview || !readingCode || photo.type !== "image/jpeg" || photo.size < 3 || photo.size > 2 * 1024 * 1024) return preview;

  // A manual code capture can still be useful when both preview generation and OCR fail.
  try {
    const bytes = new Uint8Array(await photo.arrayBuffer());
    if (bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) return;
    const parts: string[] = [];
    const chunk = 12 * 1024; // Multiple of three so only the last Base64 chunk needs padding.
    for (let i = 0; i < bytes.length; i += chunk) {
      parts.push(btoa(String.fromCharCode(...bytes.subarray(i, i + chunk))));
    }
    return "data:image/jpeg;base64," + parts.join("");
  } catch {
    // Let any successful transcription survive a failed read of the original Blob.
    return;
  }
}

// Each strip retains pixels from the original capture. Review sends this sheet only.
export async function conflictPhoto(photo: Blob, boxes: Box[]): Promise<Blob | undefined> {
  if (!boxes.length) return;
  return withSourceImage(photo, async image => {
    const scale = Math.min(1, 1600 / image.width);
    const strips = boxes.map(([left, top, right, bottom]) => {
      const x = Math.max(0, Math.floor(image.width * left / 1000) - 3);
      const y = Math.max(0, Math.floor(image.height * top / 1000) - 2);
      const w = Math.min(image.width, Math.ceil(right * image.width / 1000) + 3) - x;
      const h = Math.min(image.height, Math.ceil(bottom * image.height / 1000) + 2) - y;
      return { x, y, w, h };
    });
    const canvas = document.createElement("canvas");
    const height = strips.reduce((n,s) => n + Math.ceil(s.h * scale) + 24, 0);
    const fit = Math.min(1, 5200 / height);
    canvas.width = Math.max(64, ...strips.map(s => Math.ceil(s.w * scale * fit)));
    canvas.height = Math.ceil(height * fit);
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    ctx.scale(fit, fit);
    ctx.fillStyle = "#fff";
    ctx.fillRect(0, 0, canvas.width / fit, height);
    ctx.font = "bold 17px sans-serif";
    let y = 0;
    for (const [i, s] of strips.entries()) {
      ctx.fillStyle = "#000";
      ctx.fillText("R" + (i+1), 4, y + 18);
      y += 24;
      ctx.drawImage(image, s.x, s.y, s.w, s.h, 0, y, s.w * scale, s.h * scale);
      y += Math.ceil(s.h * scale);
    }
    const jpeg = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, "image/jpeg", .9));
    if (jpeg?.size && jpeg.size < 2 * 1024 * 1024) return jpeg;
  });
}
