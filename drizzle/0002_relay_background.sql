CREATE TABLE `relay_background` (
	`id` integer PRIMARY KEY NOT NULL,
	`owner_hash` text NOT NULL,
	`salt` text NOT NULL,
	`iv` text NOT NULL,
	`revision` integer NOT NULL,
	`write_id` text NOT NULL
);
--> statement-breakpoint
CREATE TABLE `relay_background_chunks` (
	`vault_id` integer NOT NULL,
	`position` integer NOT NULL,
	`ciphertext` text NOT NULL,
	PRIMARY KEY(`vault_id`, `position`),
	FOREIGN KEY (`vault_id`) REFERENCES `relay_background`(`id`) ON UPDATE no action ON DELETE cascade
);
