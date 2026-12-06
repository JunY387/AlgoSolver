CREATE TABLE `display_history` (
	`writer_hash` text NOT NULL,
	`question_id` text NOT NULL,
	`revision` integer NOT NULL,
	`snapshot` text NOT NULL,
	PRIMARY KEY(`writer_hash`, `question_id`),
	FOREIGN KEY (`writer_hash`) REFERENCES `display_sessions`(`writer_hash`) ON UPDATE no action ON DELETE cascade
);
--> statement-breakpoint
CREATE INDEX `display_history_room_revision` ON `display_history` (`writer_hash`,`revision`);
--> statement-breakpoint
-- PUT updates the revision only if the writer is authorized and the revision advances.
-- Archive that same write atomically. Viewer commands update only the snapshot column.
CREATE TRIGGER display_history_on_revision AFTER UPDATE OF revision ON display_sessions
WHEN NEW.snapshot IS NOT NULL AND NEW.revision > 0
BEGIN
  INSERT INTO display_history (writer_hash, question_id, revision, snapshot)
  SELECT NEW.writer_hash, json_extract(item, '$.historyId'), NEW.revision,
    json_remove(item, '$.latestFrame', '$.editorPhoto', '$.editorRows', '$.editorPreview', '$.resumeRequest', '$.captureRequest')
  FROM (
    SELECT CASE WHEN json_type(NEW.snapshot, '$.snapshot') IS NULL THEN NEW.snapshot
      ELSE json_extract(NEW.snapshot, '$.snapshot') END AS item
  )
  WHERE json_type(item, '$.historyId') = 'text'
    AND coalesce(nullif(json_extract(item, '$.title'), ''), nullif(json_extract(item, '$.statement'), ''), nullif(json_extract(item, '$.code'), '')) IS NOT NULL
  ON CONFLICT (writer_hash, question_id) DO UPDATE SET revision = excluded.revision, snapshot = excluded.snapshot
    WHERE excluded.revision > display_history.revision AND excluded.snapshot <> display_history.snapshot;
END;
