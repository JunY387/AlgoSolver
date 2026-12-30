const MAX_PHOTO_BYTES = 2 * 1024 * 1024;
const MAX_ORIGINAL_BYTES = 32 * 1024 * 1024;
// Keep roughly the same horizontal sampling density as the former left-hand
// crop, including small text on the other side of a split-screen layout.
const FRAME_SAMPLE_WIDTH = 144;
const FRAME_SAMPLE_HEIGHT = 54;
const DETAIL_COLUMNS = 12;
const DETAIL_ROWS = 6;
const TILE_WIDTH = FRAME_SAMPLE_WIDTH / DETAIL_COLUMNS;
const TILE_HEIGHT = FRAME_SAMPLE_HEIGHT / DETAIL_ROWS;
const STEADY_FRAME_MS = 1000;
const REQUEST_SPACING_MS = 2500;
const RETRY_DELAY_MS = 8000;
const MAX_SCENE_ATTEMPTS = 2;

const jpegProfiles = [
  { edge: 2048, quality: 0.9 },
  { edge: 2048, quality: 0.78 },
  { edge: 1536, quality: 0.76 },
  { edge: 1024, quality: 0.7 },
];

const cameraErrors: Record<string, string> = {
  NotAllowedError: "请允许浏览器使用摄像头，或改用拍照上传。",
  NotFoundError: "未找到可用的摄像头。你可以上传题目照片。",
  NotReadableError: "摄像头无法启动。请关闭其他使用摄像头的应用，或上传照片。",
  OverconstrainedError: "摄像头无法以当前设置启动。你可以上传题目照片。",
  SecurityError: "当前浏览器不允许访问摄像头。请在手机浏览器中打开网页，或上传照片。",
};

export async function startRearCamera(): Promise<MediaStream> {
  const media = navigator.mediaDevices;
  if (!globalThis.isSecureContext || !media?.getUserMedia) {
    throw new Error("当前页面无法打开摄像头。请在手机浏览器中打开 HTTPS 链接，或上传照片。");
  }

  const video: MediaTrackConstraints = {
    facingMode: { ideal: "environment" },
    width: { ideal: 1920 },
    height: { ideal: 1080 },
  };
  const supports = media.getSupportedConstraints?.() as (MediaTrackSupportedConstraints & { zoom?: boolean }) | undefined;
  try {
    if (supports?.zoom) {
      const withZoom = { ...video, zoom: true };
      try {
        return await media.getUserMedia({ audio: false, video: withZoom });
      } catch (error) {
        const name = error instanceof Error ? error.name : "";
        const cameraPermission = name === "NotAllowedError"
          ? await navigator.permissions?.query({ name: "camera" as PermissionName }).catch(() => undefined)
          : undefined;
        if (cameraPermission?.state !== "granted" && name !== "OverconstrainedError" && name !== "TypeError") throw error;
      }
    }
    return await media.getUserMedia({ audio: false, video });
  } catch (error) {
    const name = error instanceof Error ? error.name : "";
    throw new Error(cameraErrors[name] ?? "摄像头启动失败。请重试或上传题目照片。");
  }
}

type NativeZoomRange = { min: number; max: number; step: number };

function readZoomSetting(track: MediaStreamTrack): number | null {
  const settings = track.getSettings?.() as (MediaTrackSettings & { zoom?: number }) | undefined;
  const value = settings?.zoom;
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null;
}

export function getNativeZoom(track: MediaStreamTrack) {
  try {
    const caps = track.getCapabilities?.() as (MediaTrackCapabilities & { zoom?: Partial<NativeZoomRange> }) | undefined;
    const { min, max, step } = caps?.zoom ?? {};
    const value = readZoomSetting(track);
    if (value === null || typeof min !== "number" || typeof max !== "number" ||
        !Number.isFinite(min) || !Number.isFinite(max) || min <= 0 || max <= min ||
        typeof track.applyConstraints !== "function") return null;
    return { track, min, max, step: typeof step === "number" && Number.isFinite(step) && step > 0 ? step : 0, value };
  } catch {
    return null;
  }
}

export async function applyNativeZoom(track: MediaStreamTrack, target: number): Promise<number | null> {
  const previous = track.getConstraints?.() ?? {};
  const advanced = [...(previous.advanced ?? [])];
  // Keep the capture settings, and replace the previous zoom instead of stacking constraints.
  const retained = advanced.map((constraint: MediaTrackConstraintSet & { zoom?: number }) => {
    const other = { ...constraint };
    delete other.zoom;
    return other;
  }).filter(constraint => Object.keys(constraint).length > 0);
  const zoom = { zoom: target };
  await track.applyConstraints({ ...previous, advanced: [...retained, zoom as MediaTrackConstraintSet] });
  return readZoomSetting(track);
}

export function stopCamera(stream: MediaStream | null): void {
  stream?.getTracks().forEach((track) => track.stop());
}

export function canReadFrame(video: HTMLVideoElement | null): video is HTMLVideoElement {
  return !!video?.srcObject && !document.hidden && window.matchMedia("(orientation: landscape)").matches
    && video.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA && video.videoWidth > 0 && video.videoHeight > 0;
}

export type FrameFingerprint = { visible: Uint8Array; sensor: Uint8Array; geometry: string };
export type FrameOutcome = "detected" | "unreadable" | "ignored" | "retry";

type FrameViewport = { width: number; height: number; fit: "cover" | "contain" };

function frameCrop(video: HTMLVideoElement, zoom: number, viewport?: FrameViewport) {
  const { videoWidth, videoHeight } = video;
  let width = videoWidth / zoom;
  let height = videoHeight / zoom;
  if (viewport) {
    const fit = viewport.fit === "cover" ? Math.max : Math.min;
    const scale = fit(viewport.width / videoWidth, viewport.height / videoHeight) * zoom;
    width = Math.min(videoWidth, viewport.width / scale);
    height = Math.min(videoHeight, viewport.height / scale);
  }
  return { x: (videoWidth - width) / 2, y: (videoHeight - height) / 2, width, height };
}

export function makeFrameReader() {
  const canvas = document.createElement("canvas");
  canvas.width = FRAME_SAMPLE_WIDTH;
  canvas.height = FRAME_SAMPLE_HEIGHT;
  const context = canvas.getContext("2d", { willReadFrequently: true });
  if (!context) return null;
  context.imageSmoothingQuality = "high";

  const sampleArea = (video: HTMLVideoElement, { x, y, width, height }: ReturnType<typeof frameCrop>) => {
    context.drawImage(video, x, y, width, height, 0, 0, FRAME_SAMPLE_WIDTH, FRAME_SAMPLE_HEIGHT);
    const { data } = context.getImageData(0, 0, FRAME_SAMPLE_WIDTH, FRAME_SAMPLE_HEIGHT);
    const sample = new Uint8Array(FRAME_SAMPLE_WIDTH * FRAME_SAMPLE_HEIGHT);
    for (let index = 0; index < sample.length; index++) {
      const pixel = index * 4;
      sample[index] = (77 * data[pixel] + 150 * data[pixel + 1] + 29 * data[pixel + 2]) >> 8;
    }
    return sample;
  };

  return (video: HTMLVideoElement, zoom: number, viewport: FrameViewport, statementView = false): FrameFingerprint | null => {
    if (viewport.width <= 0 || viewport.height <= 0) return null;
    try {
      const fullFrame = frameCrop(video, 1);
      const crop = frameCrop(video, zoom, viewport);
      const sensor = sampleArea(video, fullFrame);
      // Match the exact viewport sent by capturePhoto, regardless of where
      // the task, samples, or editor are located on the physical screen.
      const visible = crop.x === 0 && crop.y === 0 ? sensor : sampleArea(video, crop);
      const geometry = `${video.videoWidth}x${video.videoHeight}/${Math.round(crop.width)}x${Math.round(crop.height)}/${statementView ? "statement" : "full"}`;
      return { visible, sensor, geometry };
    } catch {
      // A transient camera transition can make a frame unavailable to canvas.
      return null;
    }
  };
}

function detailTile(x: number, y: number) {
  return Math.floor(y / TILE_HEIGHT) * DETAIL_COLUMNS + Math.floor(x / TILE_WIDTH);
}

function framesMatch(previous: FrameFingerprint, current: FrameFingerprint, settling = false) {
  // When the answer pane opens, compare the shared camera view once before using the new crop.
  const area = previous.geometry === current.geometry ? "visible" : "sensor";
  const first = previous[area];
  const next = current[area];
  if (first.length !== next.length || !first.length) return false;
  let luminanceChange = 0;
  for (let index = 0; index < first.length; index++) {
    luminanceChange += next[index] - first[index];
  }
  const exposureShift = Math.max(-24, Math.min(24, luminanceChange / first.length));
  if (settling) return isSteady(first, next, exposureShift);

  let total = 0;
  let changed = 0;
  let detailTotal = 0;
  const detail = new Uint32Array(DETAIL_COLUMNS * DETAIL_ROWS);
  const detailPixels = new Uint8Array(detail.length);
  const net = new Float32Array(detail.length);
  for (let index = 0; index < first.length; index++) {
    const difference = Math.abs(next[index] - first[index] - exposureShift);
    total += difference;
    if (difference >= 18) changed++;
    if (difference >= 16) {
      const tile = detailTile(index % FRAME_SAMPLE_WIDTH, Math.floor(index / FRAME_SAMPLE_WIDTH));
      net[tile] += next[index] - first[index] - exposureShift;
      detail[tile] += difference;
      detailPixels[tile]++;
      detailTotal += difference;
    }
  }
  if (total > 6 * first.length || changed > first.length * .08) return false;
  // A stem or option can change while most of a page stays identical.
  // A few high-contrast samples from a blinking caret are insufficient.
  const tilePixels = TILE_WIDTH * TILE_HEIGHT;
  // A few lines of code can leave or enter several tiles at once while
  // barely changing any one tile. Count directional changes so a slight
  // camera shift (light pixels moving to adjacent pixels) largely cancels.
  let changedTiles = 0;
  for (let tile = 0; tile < detail.length; tile++) {
    if (detailPixels[tile] >= 8 && Math.abs(net[tile]) >= 3.5 * tilePixels && ++changedTiles >= 3) return false;
  }
  return !detail.some((difference, tile) => detailPixels[tile] >= 6 &&
    (difference > 8 * tilePixels || (difference >= .85 * tilePixels && difference >= .25 * detailTotal)));
}

function isSteady(first: Uint8Array, next: Uint8Array, exposureShift: number) {
  // Compare small block averages so slight hand motion across fine text doesn't reset the timer.
  const blockWidth = 4;
  const blockHeight = 3;
  const blockArea = blockWidth * blockHeight;
  const movingBlocks = new Uint8Array(DETAIL_COLUMNS * DETAIL_ROWS);
  let total = 0;
  let changed = 0;
  for (let y = 0; y < FRAME_SAMPLE_HEIGHT; y += blockHeight) {
    for (let x = 0; x < FRAME_SAMPLE_WIDTH; x += blockWidth) {
      let delta = 0;
      for (let row = 0; row < blockHeight; row++) {
        const start = (y + row) * FRAME_SAMPLE_WIDTH + x;
        for (let column = 0; column < blockWidth; column++) {
          const index = start + column;
          delta += next[index] - first[index];
        }
      }
      const difference = Math.abs(delta / blockArea - exposureShift);
      total += difference;
      if (difference >= 14) changed++;
      // A narrow scrolling panel can move while the rest of the screen is
      // stationary. Reset if six of a tile's nine blocks move significantly.
      if (difference >= 24 && ++movingBlocks[detailTile(x, y)] >= 6) return false;
    }
  }
  const blocks = first.length / blockArea;
  return total <= 7 * blocks && changed <= .16 * blocks;
}

export class AutoScanGate {
  private candidate: { frame: FrameFingerprint; since: number } | null = null;
  private lastScene: FrameFingerprint | null = null;
  private recentPages: FrameFingerprint[] = [];
  private retry: { frame: FrameFingerprint; attempts: number; after: number } | null = null;
  private availableAt = 0;

  resetObservation() {
    this.candidate = null;
  }

  resetScene(previousFrame: FrameFingerprint | null = null) {
    this.resetObservation();
    this.lastScene = previousFrame;
    this.recentPages = [];
    this.retry = null;
  }

  shouldScan(frame: FrameFingerprint, now: number, skipSeenPages = false) {
    // Don't carry motion observations across frames that still show the current question.
    if (this.lastScene && framesMatch(this.lastScene, frame)) {
      if (this.lastScene.geometry !== frame.geometry) this.lastScene = frame;
      this.resetObservation();
      return false;
    }
    if (!this.candidate || !framesMatch(this.candidate.frame, frame, true)) {
      this.candidate = { frame, since: now };
      return false;
    }
    if (now - this.candidate.since < STEADY_FRAME_MS || now < this.availableAt) return false;
    if (skipSeenPages && this.recentPages.some(previous => framesMatch(previous, frame))) {
      this.lastScene = frame;
      this.resetObservation();
      return false;
    }
    if (!this.retry || !framesMatch(this.retry.frame, frame)) return true;
    return this.retry.attempts < MAX_SCENE_ATTEMPTS && now >= this.retry.after;
  }

  complete(frame: FrameFingerprint | null, outcome: FrameOutcome, now: number) {
    this.availableAt = now + REQUEST_SPACING_MS;
    if (!frame) {
      this.resetObservation();
      return;
    }
    if (outcome === "retry" || outcome === "unreadable") {
      const attempts = this.retry && framesMatch(this.retry.frame, frame) ? this.retry.attempts + 1 : 1;
      this.retry = { frame, attempts, after: now + RETRY_DELAY_MS };
      return;
    }

    this.retry = null;
    this.lastScene = frame;
    if (!this.recentPages.some(previous => framesMatch(previous, frame))) {
      this.recentPages = [...this.recentPages.slice(-23), frame];
    }
  }
}

export async function capturePhoto(video: HTMLVideoElement, zoom: number, viewport: FrameViewport, editor = false): Promise<Blob> {
  if (!video.videoWidth || !video.videoHeight || video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA) {
    throw new Error("摄像头画面仍在加载，请稍候再拍照。");
  }

  if (viewport.width <= 0 || viewport.height <= 0) {
    throw new Error("取景画面还未显示，请稍候再扫描。");
  }

  const { x, y, width, height } = frameCrop(video, zoom, viewport);
  return encodeJpeg(video, width, height, x, y, editor);
}

export async function normalizePhoto(file: File, editor = false): Promise<Blob> {
  if (file.size > MAX_ORIGINAL_BYTES) {
    throw new Error("原始照片超过 32 MB，请选择较小的照片。");
  }
  if (file.size === 0) {
    throw new Error("照片文件为空，请重新选择。");
  }

  // ImageBitmap applies EXIF orientation on browsers that support this option.
  const bitmap = typeof createImageBitmap === "function"
    ? await createImageBitmap(file, { imageOrientation: "from-image" }).catch(() => null)
    : null;
  if (bitmap) {
    try {
      return await encodeJpeg(bitmap, bitmap.width, bitmap.height, 0, 0, editor);
    } finally {
      bitmap.close();
    }
  }

  const url = URL.createObjectURL(file);
  try {
    const image = await new Promise<HTMLImageElement>((resolve, reject) => {
      const element = new Image();
      element.onload = () => resolve(element);
      element.onerror = () => reject(new Error("无法读取这张照片，请重新拍照或选择 JPG、PNG 文件。"));
      element.src = url;
    });
    return await encodeJpeg(image, image.naturalWidth, image.naturalHeight, 0, 0, editor);
  } finally {
    URL.revokeObjectURL(url);
  }
}

// The rulers occupy new margins, never source pixels. The scan uses the same
// visible reference for reporting vertical positions on an angled phone photo.
function drawRowRulers(context: CanvasRenderingContext2D, photoWidth: number, height: number, margin: number) {
  context.fillStyle = "#18242b";
  context.fillRect(0, 0, margin, height);
  context.fillRect(photoWidth + margin, 0, margin, height);
  context.fillStyle = "#fff";
  context.font = Math.max(8, Math.round(margin / 4)) + "px monospace";
  context.textBaseline = "middle";
  for (let y = 0; y <= 1000; y += 10) {
    const position = Math.round(y * (height - 1) / 1000);
    const labeled = y % 50 === 0;
    const tick = labeled ? 6 : 3;
    context.fillRect(margin - tick, position, tick, 1);
    context.fillRect(photoWidth + margin, position, tick, 1);
    if (labeled) {
      const textY = Math.max(6, Math.min(height - 6, position));
      context.textAlign = "right";
      context.fillText("y" + y, margin - 7, textY, margin - 8);
      context.textAlign = "left";
      context.fillText("y" + y, photoWidth + margin + 7, textY, margin - 8);
    }
  }
}

async function encodeJpeg(source: CanvasImageSource, width: number, height: number, x = 0, y = 0, editor = false): Promise<Blob> {
  if (!width || !height) {
    throw new Error("无法读取照片尺寸，请重新拍照。");
  }

  const canvas = document.createElement("canvas");
  const context = canvas.getContext("2d");
  if (!context) {
    throw new Error("当前浏览器无法处理照片，请换用手机自带浏览器。");
  }

  try {
    for (const profile of jpegProfiles) {
      const scale = Math.min(1, profile.edge / Math.max(width, height));
      const photoWidth = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      const margin = editor ? Math.max(36, Math.round(canvas.height / 26)) : 0;
      canvas.width = photoWidth + margin * 2;
      context.imageSmoothingQuality = "high";
      context.fillStyle = "#fff";
      context.fillRect(0, 0, canvas.width, canvas.height);
      context.drawImage(source, x, y, width, height, margin, 0, photoWidth, canvas.height);
      if (margin) drawRowRulers(context, photoWidth, canvas.height, margin);

      const blob = await new Promise<Blob | null>((resolve) => {
        canvas.toBlob(resolve, "image/jpeg", profile.quality);
      });
      if (blob?.type === "image/jpeg" && blob.size > 0 && blob.size <= MAX_PHOTO_BYTES) {
        return blob;
      }
    }

    throw new Error("无法将照片压缩到 2 MB，请缩小取景范围后重拍。");
  } finally {
    canvas.width = 0;
    canvas.height = 0;
  }
}
