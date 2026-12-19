// Run by release-it right before the release commit (hook "before:git:beforeRelease": the git
// plugin commits in beforeRelease, after the changelog plugin has written CHANGELOG.md):
//   1. drops a duplicated "# Changelog" header block from CHANGELOG.md (the changelog plugin can
//      leave one when the release runs on Windows: it matches the old header with os.EOL);
//   2. writes CURRENT.md = the newest version section of CHANGELOG.md.
// Both files are tracked, so release-it's own `git add . --update` puts them in the release commit.
import { readFileSync, writeFileSync } from "node:fs";

const changelogPath = new URL("../CHANGELOG.md", import.meta.url);
const currentPath = new URL("../CURRENT.md", import.meta.url);

const VERSION_HEADING = /^#{2,3} \[\d/;

const lines = readFileSync(changelogPath, "utf8").replace(/\r\n/g, "\n").split("\n");

// 1. keep the first "# Changelog" header, remove any later one up to the next version heading
let seenHeader = false;
const cleaned = [];
for (let i = 0; i < lines.length; i++) {
	if (lines[i] === "# Changelog") {
		if (seenHeader) {
			while (i + 1 < lines.length && !VERSION_HEADING.test(lines[i + 1])) i++;
			continue;
		}
		seenHeader = true;
	}
	cleaned.push(lines[i]);
}
writeFileSync(changelogPath, cleaned.join("\n"));

// 2. newest version section
const start = cleaned.findIndex((line) => VERSION_HEADING.test(line));
if (start < 0) {
	console.error("sync-current: no version section found in CHANGELOG.md");
	process.exit(1);
}
let end = cleaned.findIndex((line, i) => i > start && VERSION_HEADING.test(line));
if (end < 0) end = cleaned.length;
const section = cleaned.slice(start, end).join("\n").trimEnd();

const intro = [
	"# Current Release",
	"",
	"Mirrors the newest version section from [CHANGELOG.md](CHANGELOG.md) — what's actually",
	"in the version you have installed, nothing older. For full release history, see",
	"CHANGELOG.md instead; this file always describes exactly one version.",
	"",
].join("\n");

writeFileSync(currentPath, `${intro}\n${section}\n`);
console.log("sync-current: CURRENT.md updated");
