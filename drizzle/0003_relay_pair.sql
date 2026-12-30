CREATE TABLE `relay_pair_attempts` (
	`bucket` text PRIMARY KEY NOT NULL,
	`attempts` integer NOT NULL,
	`expires_at` integer NOT NULL
);
--> statement-breakpoint
CREATE INDEX `relay_pair_attempts_expiry` ON `relay_pair_attempts` (`expires_at`);--> statement-breakpoint
CREATE TABLE `relay_pairs` (
	`code` text PRIMARY KEY NOT NULL,
	`display_hash` text NOT NULL,
	`capture_hash` text,
	`offer` text,
	`answer` text,
	`expires_at` integer NOT NULL
);
--> statement-breakpoint
CREATE INDEX `relay_pairs_expiry` ON `relay_pairs` (`expires_at`);