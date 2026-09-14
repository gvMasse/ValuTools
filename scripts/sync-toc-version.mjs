// Called by release-it's after:bump hook as `node scripts/sync-toc-version.mjs ${version}`.
// A plain Node script instead of an inline shell one-liner (the previous
// `perl -i -pe ...` command) so the version sync works identically on every
// platform release-it runs on - Node is already a hard requirement for the
// whole toolchain, perl isn't installed on Windows by default.
import { readFileSync, writeFileSync } from "node:fs";

const version = process.argv[2];
if (!version) {
	console.error("sync-toc-version: no version argument given");
	process.exit(1);
}

const tocPath = new URL("../ElvUI_ValuTools.toc", import.meta.url);
const toc = readFileSync(tocPath, "utf8");
const updated = toc.replace(/^## Version:.*$/m, `## Version: ${version}`);

if (updated === toc) {
	console.error("sync-toc-version: no '## Version:' line found to update");
	process.exit(1);
}

writeFileSync(tocPath, updated);
