CREATE TABLE `display_sessions` (
	`writer_hash` text PRIMARY KEY NOT NULL,
	`pair_code` text NOT NULL,
	`code_expires_at` integer NOT NULL,
	`viewer_hash` text,
	`expires_at` integer NOT NULL,
	`revision` integer DEFAULT 0 NOT NULL,
	`snapshot` text
);
--> statement-breakpoint
CREATE UNIQUE INDEX `display_sessions_pair_code_unique` ON `display_sessions` (`pair_code`);--> statement-breakpoint
CREATE UNIQUE INDEX `display_sessions_viewer_hash_unique` ON `display_sessions` (`viewer_hash`);--> statement-breakpoint
CREATE INDEX `display_sessions_expiry` ON `display_sessions` (`expires_at`);