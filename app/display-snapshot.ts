import { z } from "zod";
import { collectionStages } from "./long-scan";
import { editorRowLimit } from "./editor-collection";
import { editorCoverages, editorModes } from "./editor-template";

const sourcePhoto = z.string().max(180_000).regex(/^data:image\/jpeg;base64,[A-Za-z0-9+/]+=*$/);
const label = z.string().regex(/^[A-Z]$/);
const option = z.object({ label, text: z.string().max(8_000) });

const numberedRows = z.array(z.object({
  line: z.number().int().safe().positive(), text: z.string().max(16_000).regex(/^[^\r\n]*$/),
})).max(editorRowLimit);

export const displaySnapshotSchema = z.object({
  unnumbered: z.boolean().optional(),
  stitched: z.boolean().optional(),
  frameCount: z.number().int().nonnegative().max(64).optional(),
  inferredLines: z.array(z.number().int().positive().max(editorRowLimit)).max(editorRowLimit).optional(),
  assumptions: z.string().max(8000).optional(),
  separatePages: z.boolean().optional(),
  readingCode: z.boolean().optional(),
  firstLine: z.number().int().safe().positive().optional(),
  sourceRows: numberedRows.optional(),
  historyId: z.string().uuid().optional(),
  historyVersion: z.number().int().positive().safe().optional(),
  savedAt: z.number().int().positive().max(8_640_000_000_000_000).optional(),
  number: z.string().max(400).optional(),
  title: z.string().max(400),
  kind: z.enum(["algorithm", "single_choice", "multiple_choice"]),
  phase: z.enum(["collecting", "solving", "solved", "failed"]),
  summary: z.string().max(8_000),
  statement: z.string().max(24_000),
  code: z.string().max(48_000),
  approach: z.string().max(24_000),
  complexity: z.string().max(4_000),
  options: z.array(option).max(26),
  selectedOptions: z.array(label).max(26),
  message: z.string().max(1200).optional(),
  error: z.string().max(1200).optional(),
  statementPhoto: sourcePhoto.optional(),
  editorPhoto: sourcePhoto.optional(),
  latestFrame: z.string().max(12_000).optional(),
  editorPreview: z.string().max(16_000).optional(),
  editorRows: numberedRows.optional(),
  editor: z.object({ mode: z.enum(editorModes), coverage: z.enum(editorCoverages), template: z.string().max(16_000) }).optional(),
}).strict();

export type DisplaySnapshot = z.infer<typeof displaySnapshotSchema>;

export const answerHoldIdSchema = z.string().uuid();
export const captureControlSchema = z.object({
  unnumbered: z.boolean().optional(),
  frameCount: z.number().int().nonnegative().max(64).optional(),
  readingCode: z.boolean().optional(), imagesOnly: z.boolean().optional(),
  id: z.string().uuid(), target: z.enum(["statement", "editor"]), scanId: z.string().uuid().optional(),
  canReturn: z.boolean().optional(), canForceSolve: z.boolean().optional(),
  canAdvance: z.boolean().optional(), autoContinue: z.boolean().optional(), canUndo: z.boolean().optional(),
  busy: z.boolean().optional(), editorGap: z.string().max(400).optional(),
}).strict();
const click = z.object({ id: z.string().uuid(), scanId: z.string().uuid() });
const manualCaptureSchema = click.extend({ action: z.enum(["scan_statement", "scan_editor"]) }).strict();
const controlClickSchema = click.extend({ action: z.enum(["solve_current", "force_solve", "undo_frame", "toggle_auto"]) }).strict();
export const captureRequestSchema = z.union([z.object({
  id: z.string().uuid(),
  action: z.enum(["finish_statement", "solve_editor"]),
}).strict(), manualCaptureSchema, controlClickSchema, z.object({ action: z.literal("next_question"), id: z.string().uuid() }).strict(),
  z.object({ action: z.literal("append_code"), id: answerHoldIdSchema }).strict()]);
export type ManualCaptureRequest = z.infer<typeof manualCaptureSchema>;
export type CaptureControl = z.infer<typeof captureControlSchema>;
export type CaptureRequest = z.infer<typeof captureRequestSchema>;
export type CaptureClick = Extract<CaptureRequest, { scanId: string }>["action"];

export const displayScanStatusSchema = z.object({
  readingCode: z.boolean().optional(),
  message: z.string().max(1200),
  collection: z.object({
    stage: z.enum(collectionStages),
    frames: z.number().int().nonnegative(),
    retryAt: z.number().int().positive().nullable(),
    solveAt: z.number().int().positive().nullable().optional(),
  }).nullable(),
  missing: z.array(z.string().max(1100)).max(16),
  partialAnswer: z.boolean(),
  hold: z.object({ id: answerHoldIdSchema, resumeAt: z.number().int().positive().optional() }).optional(),
  nextQuestionId: z.string().uuid().optional(),
  collectionTarget: z.enum(["statement", "editor"]).optional(),
  captureControl: captureControlSchema.optional(),
  captureBlocked: z.boolean().optional(),
}).strict();

export type DisplayScanStatus = z.infer<typeof displayScanStatusSchema>;

export type DisplayRoom = { token: string; code: string; codeExpiresAt: number };
export type DisplayUpdate = { paired: boolean; revision: number; snapshot: DisplaySnapshot | null; scanStatus?: DisplayScanStatus; resumeRequest?: string; captureRequest?: CaptureRequest & { expired?: boolean }; serverNow?: number; scannerClockOffset?: number };
