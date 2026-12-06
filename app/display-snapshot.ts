import { z } from "zod";
import { collectionStages } from "./long-scan";
import { editorRowLimit } from "./editor-collection";
import { editorCoverages, editorModes } from "./editor-template";

const sourcePhoto = z.string().max(180_000).regex(/^data:image\/jpeg;base64,[A-Za-z0-9+/]+=*$/);
const label = z.string().regex(/^[A-Z]$/);
const option = z.object({ label, text: z.string().max(8_000) });

export const displaySnapshotSchema = z.object({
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
  error: z.string().max(1200).optional(),
  statementPhoto: sourcePhoto.optional(),
  editorPhoto: sourcePhoto.optional(),
  latestFrame: z.string().max(12_000).optional(),
  editorPreview: z.string().max(16_000).optional(),
  editorRows: z.array(z.object({ line: z.number().int().safe().positive(), text: z.string().max(16_000).regex(/^[^\r\n]*$/) })).max(editorRowLimit).optional(),
  editor: z.object({ mode: z.enum(editorModes), coverage: z.enum(editorCoverages), template: z.string().max(16_000) }).optional(),
}).strict();

export type DisplaySnapshot = z.infer<typeof displaySnapshotSchema>;

export const answerHoldIdSchema = z.string().uuid();
export const captureControlSchema = z.object({ id: z.string().uuid(), target: z.enum(["statement", "editor"]), scanId: z.string().uuid().optional(), canAdvance: z.boolean().optional() }).strict();
const manualCaptureSchema = z.object({
  id: z.string().uuid(),
  action: z.enum(["scan_statement", "scan_editor"]),
  scanId: z.string().uuid(),
}).strict();
export const captureRequestSchema = z.union([z.object({
  id: z.string().uuid(),
  action: z.enum(["finish_statement", "solve_editor"]),
}).strict(), manualCaptureSchema, z.object({ action: z.literal("next_question"), id: z.string().uuid() }).strict()]);
export type ManualCaptureRequest = z.infer<typeof manualCaptureSchema>;
export type CaptureControl = z.infer<typeof captureControlSchema>;
export type CaptureRequest = z.infer<typeof captureRequestSchema>;

export const displayScanStatusSchema = z.object({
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
export type DisplayUpdate = { paired: boolean; revision: number; snapshot: DisplaySnapshot | null; scanStatus?: DisplayScanStatus; resumeRequest?: string; captureRequest?: CaptureRequest; serverNow?: number; scannerClockOffset?: number };
